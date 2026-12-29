import AVFoundation
import Foundation
import OSLog

enum MicError: Error { case unavailable, format, conversion, interrupted, tooShort }

struct CaptureRoute {
    let device: AudioDeviceID?
    let format: AVAudioFormat

    enum Status: String { case verifyAudio, capturing, engineStopped, deviceChanged, formatChanged, stalled }

    /// A stopped engine has no active route. Two unknown devices are never a match.
    func check(_ active: CaptureRoute?, samples: Samples, since notice: TimeInterval?) -> Status {
        guard let active else { return .engineStopped }
        guard let device, device == active.device else { return .deviceChanged }
        guard format == active.format else { return .formatChanged }
        guard let notice else { return .verifyAudio }
        return samples.hasAudio(since: notice) ? .capturing : .stalled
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
        var route: CaptureRoute?
        var sink: Samples?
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
                let sink = try Samples(input: format)
                current.input = input
                current.route = CaptureRoute(device: deviceID ?? InputDevice.currentID(of: input), format: format)
                current.sink = sink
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
                        self?.checkInput(id, failed: failed)
                    }
                }
                try engine.start()
                DispatchQueue.main.async { ready(sink) }
            } catch {
                log.error("Microphone startup failed (code \((error as NSError).code, privacy: .public))")
                close()
                DispatchQueue.main.async { failed() }
            }
        }
    }

    private func checkInput(_ id: UInt64, since notice: TimeInterval? = nil, failed: @escaping Callback) {
        guard let stream, stream.id == id, let input = stream.input,
              let route = stream.route, let sink = stream.sink else { return }
        let active = stream.engine.isRunning
            ? CaptureRoute(device: InputDevice.currentID(of: input), format: input.inputFormat(forBus: 0))
            : nil
        let status = route.check(active, samples: sink, since: notice)
        switch status {
        case .engineStopped, .deviceChanged, .formatChanged, .stalled:
            log.error("Recording interrupted after a configuration change (\(status.rawValue, privacy: .public))")
        case .capturing:
            log.notice("Audio configuration changed. Same input is still delivering audio.")
            return
        case .verifyAudio:
            // A running engine can still have a stalled tap. Check once without
            // delaying capture or key-up. A finished or replaced stream is ignored.
            let now = ProcessInfo.processInfo.systemUptime
            queue.asyncAfter(deadline: .now() + .milliseconds(500)) { [weak self] in
                self?.checkInput(id, since: now, failed: failed)
            }
            return
        }
        close()
        DispatchQueue.main.async { failed() }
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
        guard let stream, stream.id == id, let sink = stream.sink else {
            reply.resume(throwing: MicError.interrupted)
            return
        }
        if let result = sink.takeIfFinished(released: released) {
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
        if let sink = old.sink {
            sink.discard()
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
