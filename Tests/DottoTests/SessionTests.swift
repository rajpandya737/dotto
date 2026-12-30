import AVFoundation
import AppKit
import OSLog
import Testing
@testable import Dotto

private final class Fixture: Recording {
    let meter = Meter()
    let samples: [Float]
    private let failure = OSAllocatedUnfairLock<(@Sendable (CaptureFailure) -> Void)?>(initialState: nil)

    init(_ samples: [Float]) { self.samples = samples }
    func start(uid: String?, failure: @escaping @Sendable (CaptureFailure) -> Void) {
        self.failure.withLock { $0 = failure }
    }
    func disconnect() { failure.withLock { $0 }?(.unavailable) }
    func finish() async throws -> [Float] { samples }
    func cancel() {}
}

private actor Field: TextDelivery {
    var insertions = 0
    var skipped = 0
    var unconfirmed = 0
    private var acknowledgeOnly = false
    func ignoreNextEdit() { acknowledgeOnly = true }
    func destination(pid: pid_t) -> Destination? {
        let item = AXUIElementCreateApplication(getpid())
        return Destination(pid: getpid(), window: item, field: item, selection: nil, role: kAXTextFieldRole, terminal: false)
    }
    func insert(_ text: String, at target: Destination?) -> DeliveryResult {
        guard target != nil else {
            skipped += 1
            return .manual
        }
        if acknowledgeOnly {
            acknowledgeOnly = false
            unconfirmed += 1
            return .unconfirmed
        }
        if !text.isEmpty { insertions += 1 }
        return .changed
    }
}

@Test @MainActor func staleDisconnectSleepAndRapidTap() async throws {
    let first = Fixture([])
    let second = Fixture([])
    var records = [first, second]
    let controller = Dictation(delivery: Field(), bubble: nil, recorder: { records.removeFirst() })
    controller.press(uid: nil)
    controller.release()
    #expect(controller.phase == .idle)
    controller.press(uid: nil)
    first.disconnect()
    try await Task.sleep(for: .milliseconds(10))
    #expect(controller.phase == .recording)
    second.disconnect()
    try await Task.sleep(for: .milliseconds(10))
    #expect(controller.phase == .idle)
    for _ in 0..<100 {
        records.append(Fixture([]))
        controller.press(uid: nil)
        controller.cancel()
        controller.release()
        #expect(controller.phase == .idle)
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DOTTO_TEST_WAV"] != nil))
@MainActor func consecutiveHolds() async throws {
    let environment = ProcessInfo.processInfo.environment
    let wav = try #require(environment["DOTTO_TEST_WAV"])
    let file = try AVAudioFile(forReading: URL(filePath: wav))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
    try file.read(into: buffer)
    let data = try #require(buffer.floatChannelData)
    let samples = Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
    let field = Field()
    var clicks: UInt32 = 0
    let controller = Dictation(delivery: field, bubble: nil, clickCount: { clicks }, recorder: { Fixture(samples) })
    try await controller.speech.prepare()
    let runs = Int(environment["DOTTO_RUNS"] ?? "") ?? 100
    for index in 0..<(runs + 3) {
        if index == runs + 2 { await field.ignoreNextEdit() }
        controller.press(uid: nil)
        #expect(controller.phase == .recording)
        try await Task.sleep(for: .milliseconds(145))
        controller.release()
        controller.release()
        if index == runs { controller.changedFocus(to: nil) }
        if index == runs + 1 { clicks += 1 }
        let timeout = ContinuousClock.now.advanced(by: .seconds(10))
        while controller.phase != .idle && ContinuousClock.now < timeout {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(controller.phase == .idle)
    }
    let inserted = await field.insertions
    let skipped = await field.skipped
    #expect(inserted == runs)
    #expect(skipped == 2)
    #expect(await field.unconfirmed == 1)
    #expect(controller.pending != nil)
    controller.clearPending()
    #expect(controller.pending == nil)
    print("Lifecycle completions=\(inserted + skipped + 1) inserted=\(inserted) focusFallback=\(skipped) unconfirmed=1")
}
