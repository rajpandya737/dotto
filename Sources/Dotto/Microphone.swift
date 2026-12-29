import AVFoundation
import Foundation
import OSLog

enum MicError: Error { case unavailable, format, conversion, interrupted, tooShort }

/// Runs on the input queue. Invalidate the samples before notifying the app
/// so a racing key-up cannot deliver a partial recording.
final class CaptureMonitor {
    enum Failure: String { case engineStopped, deviceChanged, formatChanged, stalled }

    let samples: Samples
    private let uid: String?
    private let format: AVAudioFormat
    private var failed: ((Failure) -> Void)?

    init(uid: String?, format: AVAudioFormat, failed: @escaping (Failure) -> Void) throws {
        self.uid = uid
        self.format = format
        self.samples = try Samples(input: format)
        self.failed = failed
    }

    func checkRoute(uid active: String?, format current: AVAudioFormat) {
        guard let uid, uid == active else { return interrupt(.deviceChanged) }
        guard format == current else { return interrupt(.formatChanged) }
    }

    func checkProgress(running: Bool, since time: TimeInterval) {
        guard running else { return interrupt(.engineStopped) }
        guard samples.hasAudio(since: time) else { return interrupt(.stalled) }
    }

    func interrupt(_ reason: Failure) {
        guard let failed else { return }
        self.failed = nil
        samples.discard()
        failed(reason)
    }
}

/// Engine creation, route changes and teardown run on one serial queue.
/// Each tap owns its converter and sink. A retired tap can never write into
/// the next utterance, even if its last render callback is still in flight.
final class Microphone: @unchecked Sendable {
    typealias Callback = @MainActor @Sendable () -> Void
    private let log = Logger(subsystem: "com.rajpandya.dotto", category: "Microphone")
    private let queue = DispatchQueue(label: "Dotto.input", qos: .userInitiated)
    private var stream: Stream?

    private final class Stream {
        let id: UInt64
        let engine = AVAudioEngine()
        var input: AVAudioInputNode?
        var monitor: CaptureMonitor?
        var observer: NSObjectProtocol?
        init(id: UInt64) { self.id = id }
    }

    func start(_ id: UInt64, device: InputDevice?, ready: @escaping @MainActor @Sendable (Samples) -> Void,
               failed: @escaping Callback) {
        queue.async { [self] in
            close()
            let current = Stream(id: id)
            stream = current
            let engine = current.engine
            do {
                let deviceID = try device?.resolve()
                let input = engine.inputNode
                if let deviceID { try InputDevice.route(deviceID, to: input) }
                let format = input.inputFormat(forBus: 0)
                let uid = InputDevice.currentUID(of: input)
                if let device, uid != device.uid { throw MicError.unavailable }
                let monitor = try CaptureMonitor(uid: uid, format: format) { [weak self] reason in
                    guard let self, self.stream?.id == id else { return }
                    self.log.error("Recording interrupted (\(reason.rawValue, privacy: .public))")
                    self.close()
                    DispatchQueue.main.async { failed() }
                }
                let sink = monitor.samples
                current.input = input
                current.monitor = monitor
                // The tap supplies the original buffers for recognition. The sink
                // also sees each hardware render cycle, before the tap batches them.
                if let meter = sink.meter {
                    let node = meter.makeNode()
                    engine.attach(node)
                    engine.connect(input, to: node, format: format)
                }
                input.installTap(onBus: 0, bufferSize: 1024, format: sink.meter == nil ? format : nil) { buffer, _ in
                    sink.consume(buffer)
                }
                current.observer = NotificationCenter.default.addObserver(
                    forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
                ) { [weak self] _ in
                    // Routing the input can post a notice on either side of engine.start().
                    // Inspect the engine only after start returns, off the notification thread.
                    self?.queue.async { [weak self] in
                        self?.checkInput(id)
                    }
                }
                try engine.start()
                watchProgress(id)
                DispatchQueue.main.async { ready(sink) }
            } catch {
                log.error("Microphone startup failed (code \((error as NSError).code, privacy: .public))")
                close()
                DispatchQueue.main.async { failed() }
            }
        }
    }

    private func checkInput(_ id: UInt64) {
        guard let stream, stream.id == id, let input = stream.input,
              let monitor = stream.monitor else { return }
        guard stream.engine.isRunning else { return monitor.interrupt(.engineStopped) }
        monitor.checkRoute(uid: InputDevice.currentUID(of: input), format: input.inputFormat(forBus: 0))
        if self.stream?.id == id { log.notice("Audio configuration changed. Microphone route unchanged.") }
    }

    // A stopped engine or stalled tap doesn't always post a configuration notice.
    // Only check the engine flag and buffer timestamp here. No device enumeration.
    private func watchProgress(_ id: UInt64) {
        let start = ProcessInfo.processInfo.systemUptime
        queue.asyncAfter(deadline: .now() + .seconds(1)) { [weak self] in
            guard let self, let stream = self.stream, stream.id == id,
                  let monitor = stream.monitor else { return }
            monitor.checkProgress(running: stream.engine.isRunning, since: start)
            if self.stream?.id == id { self.watchProgress(id) }
        }
    }

    func finish(_ id: UInt64) async throws -> [Float] {
        let released = ProcessInfo.processInfo.systemUptime
        return try await withCheckedThrowingContinuation { continuation in
            queue.asyncAfter(deadline: .now() + .milliseconds(80)) { [self] in
                drain(id, released: released, reply: continuation)
            }
        }
    }

    private func drain(_ id: UInt64, released: TimeInterval,
                       reply: CheckedContinuation<[Float], Error>) {
        guard let stream, stream.id == id, let monitor = stream.monitor else {
            reply.resume(throwing: MicError.interrupted)
            return
        }
        guard stream.engine.isRunning else {
            monitor.interrupt(.engineStopped)
            reply.resume(throwing: MicError.interrupted)
            return
        }
        if let result = monitor.samples.takeIfFinished(released: released) {
            // Decoding can proceed while Core Audio releases the device.
            reply.resume(with: result)
            close()
        } else {
            queue.asyncAfter(deadline: .now() + .milliseconds(20)) { [self] in
                drain(id, released: released, reply: reply)
            }
        }
    }

    func cancel(_ id: UInt64) {
        queue.async { [self] in
            if stream?.id == id { close() }
        }
    }

    private func close() {
        guard let old = stream else { return }
        stream = nil
        if let observer = old.observer { NotificationCenter.default.removeObserver(observer) }
        if let monitor = old.monitor {
            monitor.samples.discard()
            old.input?.removeTap(onBus: 0)
        }
        old.engine.stop()
        // Keep the stopped engine around for late Core Audio property callbacks.
        let engine = old.engine
        queue.asyncAfter(deadline: .now() + 3, execute: DispatchWorkItem {
            withExtendedLifetime(engine) {}
        })
    }
}

/// Only the audio tap runs the converter. The lock protects the handoff of
/// an utterance to the control queue, never Core Audio calls.
final class Samples: @unchecked Sendable {
    private let lock = NSLock()
    private let converter: AVAudioConverter
    let meter: LiveMeter?
    private let target: AVAudioFormat
    private var samples: [Float] = []
    private var lastBuffer: TimeInterval = 0
    private var peak: Float = 0
    private var failed = false
    private var closed = false

    init(input: AVAudioFormat) throws {
        guard input.sampleRate > 0, input.channelCount > 0,
              let target = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
              let converter = AVAudioConverter(from: input, to: target) else {
            throw MicError.format
        }
        meter = input.commonFormat == .pcmFormatFloat32 && !input.isInterleaved
            ? LiveMeter(sampleRate: input.sampleRate) : nil
        self.target = target
        self.converter = converter
        samples.reserveCapacity(16_000 * 8)
    }

    func consume(_ input: AVAudioPCMBuffer) {
        let time = ProcessInfo.processInfo.systemUptime
        let capacity = AVAudioFrameCount(ceil(Double(input.frameLength) * 16_000 / input.format.sampleRate)) + 256
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else {
            lock.withLock { failed = true }
            return
        }
        let source = BlockInput(input)
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, state in source.next(state) }
        guard status != .error, let channel = out.floatChannelData?[0] else {
            lock.withLock { failed = true }
            return
        }
        guard out.frameLength > 0 else { return }
        let values = UnsafeBufferPointer(start: channel, count: Int(out.frameLength))
        let level = Self.rms(values)
        lock.withLock {
            guard !closed, !failed else { return }
            // Bound memory even if a keyboard release or timer is lost.
            guard samples.count + values.count <= 16_000 * 121 else { failed = true; return }
            samples.append(contentsOf: values)
            peak = max(peak, level)
            lastBuffer = time
        }
    }

    /// The UI reads a bounded copy. A stalled or retired tap must not leave a frozen waveform.
    func recentFrames(count: Int) -> [Float] {
        lock.withLock {
            guard !closed, !failed, samples.count >= count,
                  ProcessInfo.processInfo.systemUptime - lastBuffer < 0.15 else { return [] }
            return Array(samples.suffix(count))
        }
    }

    func hasAudio(since time: TimeInterval) -> Bool {
        lock.withLock { !closed && !failed && lastBuffer > time }
    }

    private static func rms<C: Collection>(_ values: C) -> Float where C.Element == Float {
        guard !values.isEmpty else { return 0 }
        return sqrt(values.reduce(Float.zero) { $0 + $1 * $1 } / Float(values.count))
    }

    func takeIfFinished(released: TimeInterval) -> Result<[Float], Error>? {
        lock.withLock {
            if failed { return .failure(MicError.conversion) }
            guard !closed else { return .failure(MicError.interrupted) }
            let elapsed = ProcessInfo.processInfo.systemUptime - released
            guard EndOfSpeech.finished(elapsed: elapsed, hasNewAudio: lastBuffer >= released,
                                       rms: Self.rms(samples.suffix(1_440)), peak: peak) else { return nil }
            closed = true
            defer { samples = [] }
            guard samples.count >= 4_000 else { return .failure(MicError.tooShort) }
            guard lastBuffer >= released else { return .failure(MicError.interrupted) }
            return .success(samples)
        }
    }

    func discard() {
        lock.withLock { closed = true; samples = [] }
    }
}

// Each conversion can ask for the same frames more than once. End this
// buffer with noDataNow so the converter stays usable for the next tap.
private final class BlockInput: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?
    init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
    func next(_ state: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        guard let buffer else { state.pointee = .noDataNow; return nil }
        self.buffer = nil
        state.pointee = .haveData
        return buffer
    }
}
