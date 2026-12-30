import Accelerate
import AVFoundation
import CoreAudio
import OSLog
import QuartzCore

struct Microphone: Sendable, Equatable {
    let uid: String
    let name: String
    let bluetooth: Bool

    static func inputs() -> [Microphone] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified)
            .devices.filter(\.isConnected).map {
                Microphone(uid: $0.uniqueID, name: $0.localizedName,
                           bluetooth: $0.transportType == kAudioDeviceTransportTypeBluetooth ||
                                      $0.transportType == kAudioDeviceTransportTypeBluetoothLE)
            }
    }

    // Read the system device without changing the audio route.
    static func defaultUID(_ selector: AudioObjectPropertySelector = kAudioHardwarePropertyDefaultInputDevice) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout.size(ofValue: device))
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0,
                                         nil, &size, &device) == noErr, device != 0 else { return nil }
        address.mSelector = kAudioDevicePropertyDeviceUID
        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout.size(ofValue: uid))
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid) == noErr else { return nil }
        return uid?.takeRetainedValue() as String?
    }
}

enum CaptureFailure: Error, Equatable {
    case unavailable, interrupted, stalled, invalidFormat, limit

    var message: String {
        switch self {
        case .unavailable: "Reconnect the selected microphone or choose another input."
        case .interrupted: "Recording stopped. Check the microphone and try again."
        case .stalled: "No audio arrived. Check the input and try again."
        case .invalidFormat: "This microphone could not supply audio. Choose another input."
        case .limit: "Recording stopped after 10 minutes. Try shorter sections."
        }
    }
}

struct CaptureHealth {
    let start: Double
    var last: Double?
    var restarted = false

    enum Action: Equatable { case wait, restart, fail(CaptureFailure) }

    func check(at now: Double, connected: Bool, running: Bool) -> Action {
        guard connected else { return .fail(.unavailable) }
        // Route changes can stop and resume I/O while a headset negotiates its rate.
        if let last {
            if now - last < 0.85 { return .wait }
            return .fail(running ? .stalled : .interrupted)
        }
        if !running && !restarted && now - start > 0.45 { return .restart }
        return now - start > 3.5 ? .fail(.stalled) : .wait
    }
}

final class Meter: Sendable {
    private let level = OSAllocatedUnfairLock(initialState: Float(-1))

    func update(_ samples: UnsafePointer<Float>, count: Int) {
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(count))
        let value = min(1, max(0, (20 * log10f(max(rms, 0.00001)) + 57) / 45))
        _ = level.withLockIfAvailable { $0 = max(value, $0 * 0.82) }
    }

    func read() -> Float { level.withLock { $0 } }
}

protocol Recording: Sendable {
    var meter: Meter { get }
    func start(uid: String?, failure: @escaping @Sendable (CaptureFailure) -> Void)
    func finish() async throws -> [Float]
    func cancel()
}

// One serial queue owns capture control, the echo engine slot and AVCapture
// callbacks. Each hold owns its own samples, meter and health timer.
final class Capture: NSObject, Recording, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    static let maximumFrames = 16_000 * 600
    static let queue = DispatchQueue(label: "Dotto.capture", qos: .userInitiated)
    let meter = Meter()
    private let cancelled = OSAllocatedUnfairLock(initialState: false)
    private var session: AVCaptureSession?
    private var echo: EchoEngine?
    private var output: AVCaptureAudioDataOutput?
    private var device: AVCaptureDevice?
    private var samples = [Float]()
    private var health = CaptureHealth(start: 0)
    private var timer: DispatchSourceTimer?
    private var failure: CaptureFailure?
    private var ended = false
    private var onFailure: (@Sendable (CaptureFailure) -> Void)?
    private var firstBufferMS: Double?

    func startupTime() async -> Double? {
        await withCheckedContinuation { reply in Self.queue.async { [self] in reply.resume(returning: firstBufferMS) } }
    }

    func start(uid: String?, failure: @escaping @Sendable (CaptureFailure) -> Void) {
        let start = CACurrentMediaTime()
        if let uid {
            begin(uid, at: start, failure: failure)
        } else {
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                begin(Microphone.defaultUID(), at: start, failure: failure)
            }
        }
    }

    private func begin(_ uid: String?, at start: Double, failure: @escaping @Sendable (CaptureFailure) -> Void) {
        Self.queue.async { [self] in
            guard !ended, !cancelled.withLock({ $0 }) else { return }
            onFailure = failure
            health = CaptureHealth(start: start)
            guard let selected = uid else { return fail(.unavailable) }
            if let engine = EchoCancellation.shared.take(for: selected) {
                do {
                    try engine.start(meter: meter)
                    echo = engine
                    guard !cancelled.withLock({ $0 }) else { close(); return }
                    guard EchoCancellation.shared.valid(engine) else { return fail(.interrupted) }
                    log.notice("Using built-in echo cancellation")
                    return monitor()
                } catch {
                    _ = engine.pause()
                    EchoCancellation.shared.release(engine, reusable: false)
                    log.error("Echo cancellation unavailable. Starting the selected microphone directly.")
                }
            }
            guard !cancelled.withLock({ $0 }) else { close(); return }
            guard let source = AVCaptureDevice(uniqueID: selected), source.uniqueID == selected,
                  source.isConnected, source.hasMediaType(.audio) else { return fail(.unavailable) }
            device = source
            startSession(source)
        }
    }

    private func startSession(_ source: AVCaptureDevice) {
        let session = AVCaptureSession()
        let output = AVCaptureAudioDataOutput()
        guard let input = try? AVCaptureDeviceInput(device: source), session.canAddInput(input)
        else { return fail(.unavailable) }
        session.addInput(input)
        guard session.canAddOutput(output) else { return fail(.invalidFormat) }
        session.addOutput(output)
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000.0,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        self.session = session
        self.output = output
        samples.reserveCapacity(16000 * 20)
        guard !cancelled.withLock({ $0 }) else { close(); return }
        output.setSampleBufferDelegate(self, queue: Self.queue)
        session.startRunning()
        monitor()
    }

    private func monitor() {
        // Check progress only while recording. Notifications alone aren't errors.
        let timer = DispatchSource.makeTimerSource(queue: Self.queue)
        timer.setEventHandler { [weak self] in self?.checkHealth() }
        timer.schedule(deadline: .now() + .milliseconds(500), repeating: .milliseconds(500),
                       leeway: .milliseconds(50))
        self.timer = timer
        timer.resume()
    }

    private func checkHealth(finishing: Bool = false) {
        guard !ended else { return }
        if let echo {
            guard EchoCancellation.shared.valid(echo), let status = echo.status else { return fail(.interrupted) }
            if let issue = status.failure { return fail(issue) }
            if let first = status.first, health.last == nil { firstAudio(at: first) }
            health.last = status.last
            switch health.check(at: CACurrentMediaTime(), connected: true, running: echo.running) {
            case .wait: break
            case .restart:
                // No samples arrived. Retry the same route exactly once.
                guard !finishing, !cancelled.withLock({ $0 }) else { return }
                health.restarted = true
                do { try echo.resume() }
                catch { fail(.interrupted) }
            case .fail(let issue): fail(issue)
            }
            return
        }
        guard let session, let device else { return }
        switch health.check(at: CACurrentMediaTime(), connected: device.isConnected, running: session.isRunning) {
        case .wait: break
        case .restart:
            health.restarted = true
            session.startRunning()
        case .fail(let issue): fail(issue)
        }
    }

    private func firstAudio(at now: Double) {
        firstBufferMS = (now - health.start) * 1000
        log.notice("First audio after \(Int((now - self.health.start) * 1000)) ms")
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard !ended, output === self.output, let device, device.isConnected else { return }
        let count = CMSampleBufferGetNumSamples(buffer)
        guard count > 0 else { return }
        guard let format = CMSampleBufferGetFormatDescription(buffer),
              let audio = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              audio.mFormatID == kAudioFormatLinearPCM, audio.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              audio.mSampleRate == 16000, audio.mChannelsPerFrame == 1, audio.mBytesPerFrame == 4,
              let block = CMSampleBufferGetDataBuffer(buffer),
              CMBlockBufferGetDataLength(block) == count * 4
        else { return fail(.invalidFormat) }
        let now = CACurrentMediaTime()
        if health.last == nil { firstAudio(at: now) }
        health.last = now
        if samples.count + count > Self.maximumFrames { return fail(.limit) }
        var data: UnsafeMutablePointer<Int8>?
        var length = 0
        if CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: &length,
                                       totalLengthOut: nil, dataPointerOut: &data) == noErr,
           length == count * 4, let data {
            let floats = UnsafeRawPointer(data).assumingMemoryBound(to: Float.self)
            meter.update(floats, count: count)
            samples.append(contentsOf: UnsafeBufferPointer(start: floats, count: count))
        } else {
            let offset = samples.count
            samples.append(contentsOf: repeatElement(0, count: count))
            let status = samples.withUnsafeMutableBufferPointer { values in
                let base = values.baseAddress! + offset
                let result = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * 4, destination: base)
                meter.update(base, count: count)
                return result
            }
            if status != noErr { fail(.invalidFormat) }
        }
    }

    private func fail(_ issue: CaptureFailure) {
        failure = issue
        let callback = onFailure
        close()
        callback?(issue)
    }

    @discardableResult
    private func close() -> EchoBuffer? {
        ended = true
        timer?.cancel()
        timer = nil
        onFailure = nil
        output?.setSampleBufferDelegate(nil, queue: nil)
        session?.stopRunning()
        let captured = echo?.pause()
        if let echo {
            if !EchoCancellation.shared.valid(echo), failure == nil { failure = .interrupted }
            self.echo = nil
            EchoCancellation.shared.release(echo, reusable: failure == nil)
        }
        device = nil
        session = nil
        output = nil
        samples = []
        return captured
    }

    func cancel() {
        cancelled.withLock { $0 = true }
        Self.queue.async { [self] in close() }
    }

    func finish() async throws -> [Float] {
        try await withCheckedThrowingContinuation { continuation in
            Self.queue.async { [self] in
                if !ended && (echo != nil || !samples.isEmpty) { checkHealth(finishing: true) }
                if echo != nil {
                    let captured = close()
                    if let failure { continuation.resume(throwing: failure) }
                    else if let captured { continuation.resume(with: Result { try captured.result() }) }
                    else { continuation.resume(throwing: CaptureFailure.stalled) }
                    return
                }
                // The serial queue will close this input before starting the next.
                // Let recognition overlap the synchronous Core Audio teardown.
                defer { close() }
                let result = samples
                if let failure { continuation.resume(throwing: failure) }
                else if result.isEmpty { continuation.resume(throwing: CaptureFailure.stalled) }
                else { continuation.resume(returning: result) }
            }
        }
    }
}
