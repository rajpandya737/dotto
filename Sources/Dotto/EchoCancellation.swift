import AVFoundation
import CoreAudio
import OSLog
import QuartzCore

// Voice processing follows the system devices. A built-in microphone selected
// explicitly in Dotto must never turn into another mic when the default changes.
struct EchoRoute: Equatable, Sendable {
    let input: String
    let output: String

    static func eligible(selected: String?, input: String?, output: String?) -> EchoRoute? {
        // Apple silicon exposes a separate device for the headphone jack.
        guard let input, let output, input == "BuiltInMicrophoneDevice",
              output == "BuiltInSpeakerDevice", selected == nil || selected == input else { return nil }
        return EchoRoute(input: input, output: output)
    }

    static func current(selected: String?) -> EchoRoute? {
        eligible(selected: selected, input: Microphone.defaultUID(),
                 output: Microphone.defaultUID(kAudioHardwarePropertyDefaultOutputDevice))
    }
}

// Observe every default-device change, including a quick switch away and back.
// The listener invalidates tickets without waiting for engine.start or pause.
final class RouteGeneration: Sendable {
    private let value = OSAllocatedUnfairLock(initialState: UInt64(0))
    var current: UInt64 { value.withLock { $0 } }
    func invalidate() { value.withLock { $0 &+= 1 } }
}

// Capture.queue owns the slot. The worker resolves the route and prepares a
// stopped graph. Never wait for Core Audio property reads on release or cancel.
final class EchoCancellation: @unchecked Sendable {
    static let shared = EchoCancellation()
    private let worker = DispatchQueue(label: "Dotto.echo.prepare", qos: .userInitiated)
    private let generation = RouteGeneration()
    private var observing = true
    private var enabled = false
    private var selected: String?
    private var preparing = false
    private var inUse = false
    private var ready: EchoEngine?

    private init() {
        let events = DispatchQueue(label: "Dotto.echo.routes", qos: .userInitiated)
        for selector in [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDefaultOutputDevice] {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            let result = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, events) {
                [weak self] _, _ in
                guard let self else { return }
                self.generation.invalidate()
                Capture.queue.async { self.refresh() }
            }
            if result != noErr { observing = false }
        }
    }

    func configure(enabled: Bool, selected: String?) {
        Capture.queue.async { [self] in
            let active = enabled && observing
            if self.enabled != active || self.selected != selected { generation.invalidate() }
            self.enabled = active
            self.selected = selected
            refresh()
        }
    }

    private func refresh() {
        let ticket = generation.current
        if ready?.generation != ticket { ready = nil }
        guard enabled, !preparing, !inUse, ready == nil else { return }
        preparing = true
        worker.async { [self, selected] in
            let result: EchoEngine?
            if let route = EchoRoute.current(selected: selected), ticket == generation.current {
                do {
                    let engine = try EchoEngine(route: route, generation: ticket)
                    try engine.prepare()
                    result = engine
                } catch {
                    log.error("Could not prepare echo cancellation. Using regular capture.")
                    result = nil
                }
            } else {
                result = nil
            }
            Capture.queue.async { [self] in
                preparing = false
                guard ticket == generation.current else { return refresh() }
                ready = result
                if result != nil { log.notice("Echo cancellation prepared") }
            }
        }
    }

    // The following methods are called only on Capture.queue.
    func take(for uid: String) -> EchoEngine? {
        guard let ready, valid(ready), uid == ready.route.input else {
            refresh()
            return nil
        }
        self.ready = nil
        inUse = true
        return ready
    }

    func valid(_ engine: EchoEngine) -> Bool {
        enabled && engine.generation == generation.current
    }

    func release(_ engine: EchoEngine, reusable: Bool) {
        inUse = false
        if reusable && valid(engine) { ready = engine }
        else { refresh() }
    }
}

// The render thread is the only writer while running. Allocate the bounded
// storage before start and read it only after stop has quiesced the sink.
final class EchoBuffer: @unchecked Sendable {
    struct Progress {
        var first: Double?
        var last: Double?
        var failure: CaptureFailure?
    }

    private let limit: Int
    private let storage: UnsafeMutablePointer<Float>
    private var count = 0
    private var progress = Progress()
    private let published = OSAllocatedUnfairLock(initialState: Progress())
    private let meter: Meter

    init(meter: Meter, limit: Int = Capture.maximumFrames) {
        self.meter = meter
        self.limit = limit
        // Reserve address space. Only pages containing actual samples are touched.
        storage = .allocate(capacity: limit)
    }

    deinit { storage.deallocate() }

    func receive(_ data: AudioBuffer, frames: Int, now: Double = CACurrentMediaTime()) {
        guard frames > 0 else { return }
        defer {
            // A busy reader may miss a meter tick, never an audio frame.
            _ = published.withLockIfAvailable { $0 = progress }
        }
        guard progress.failure == nil else { return }
        guard let raw = data.mData, data.mNumberChannels == 1,
              Int(data.mDataByteSize) == frames * MemoryLayout<Float>.stride else {
            progress.failure = .invalidFormat
            return
        }
        guard frames <= limit - count else {
            progress.failure = .limit
            return
        }
        let samples = raw.assumingMemoryBound(to: Float.self)
        storage.advanced(by: count).initialize(from: samples, count: frames)
        count += frames
        if count == frames { progress.first = now }
        progress.last = now
        meter.update(samples, count: frames)
    }

    var status: Progress { published.withLock { $0 } }

    func result() throws -> [Float] {
        if let failure = progress.failure { throw failure }
        guard count > 0 else { throw CaptureFailure.stalled }
        return Array(UnsafeBufferPointer(start: storage, count: count))
    }
}

final class EchoEngine: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private var buffer: EchoBuffer?
    let route: EchoRoute
    let generation: UInt64
    var running: Bool { engine.isRunning }
    var status: EchoBuffer.Progress? { buffer?.status }

    init(route: EchoRoute, generation: UInt64) throws {
        self.route = route
        self.generation = generation
        let input = engine.inputNode
        try input.setVoiceProcessingEnabled(true)
        input.isVoiceProcessingAGCEnabled = false
        input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1) else {
            throw CaptureFailure.invalidFormat
        }
        let sink = AVAudioSinkNode { [weak self] _, frames, list in
            self?.buffer?.receive(list.pointee.mBuffers, frames: Int(frames))
            return noErr
        }
        engine.attach(sink)
        engine.connect(input, to: sink, format: format)
        // VoiceProcessingIO requires matching client formats on both sides.
        // No microphone audio is connected to the output.
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: format)
    }

    func prepare() throws {
        engine.prepare()
        try validate()
    }

    private func validate() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard input.isVoiceProcessingEnabled, !input.isVoiceProcessingBypassed,
              format.sampleRate == 16_000, format.channelCount == 1, format.commonFormat == .pcmFormatFloat32
        else { throw CaptureFailure.invalidFormat }
    }

    func start(meter: Meter) throws {
        buffer = EchoBuffer(meter: meter)
        try resume()
    }

    func resume() throws {
        try engine.start()
        try validate()
    }

    func pause() -> EchoBuffer? {
        // Stop hardware I/O while retaining the prepared graph for the next
        // hold. Flush signal processing state and detach this hold's storage.
        engine.pause()
        engine.reset()
        defer { buffer = nil }
        return buffer
    }
}
