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

// The capture queue owns the slot. Only a stopped engine can move to the
// preparation queue. Never wait for preparation in the shortcut handler.
final class EchoCancellation: @unchecked Sendable {
    static let shared = EchoCancellation()
    private let worker = DispatchQueue(label: "Dotto.echo.prepare", qos: .userInitiated)
    private var enabled = false
    private var selected: String?
    private var route: EchoRoute?
    private var generation = 0
    private var preparing = false
    private var inUse = false
    private var ready: EchoEngine?

    private init() {
        for selector in [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDefaultOutputDevice] {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, Capture.queue) {
                [weak self] _, _ in self?.refresh()
            }
        }
    }

    func configure(enabled: Bool, selected: String?) {
        Capture.queue.async { [self] in
            self.enabled = enabled
            self.selected = selected
            refresh()
        }
    }

    private func refresh() {
        let next = enabled ? EchoRoute.current(selected: selected) : nil
        if next != route {
            generation &+= 1
            route = next
            ready = nil
        }
        prepare()
    }

    private func prepare() {
        guard let route, !preparing, !inUse, ready == nil else { return }
        preparing = true
        let ticket = generation
        worker.async { [self] in
            let result: EchoEngine?
            do {
                let engine = try EchoEngine()
                try engine.prepare()
                result = engine
            } catch {
                log.error("Could not prepare echo cancellation. Using regular capture.")
                result = nil
            }
            Capture.queue.async { [self] in
                preparing = false
                guard ticket == generation, self.route == route,
                      EchoRoute.current(selected: selected) == route else {
                    refresh()
                    return
                }
                ready = result
                if result != nil { log.notice("Echo cancellation prepared") }
            }
        }
    }

    // The following methods are called only on Capture.queue.
    func take(for uid: String) -> EchoEngine? {
        guard enabled else { return nil }
        refresh()
        guard let ready, uid == route?.input else { return nil }
        self.ready = nil
        inUse = true
        ready.generation = generation
        return ready
    }

    func valid(_ engine: EchoEngine) -> Bool {
        engine.generation == generation && route != nil && EchoRoute.current(selected: selected) == route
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

    func receive(_ data: AudioBuffer, frames: Int) {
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
        let now = CACurrentMediaTime()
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
    var generation = 0
    var running: Bool { engine.isRunning }
    var status: EchoBuffer.Progress? { buffer?.status }

    init() throws {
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
