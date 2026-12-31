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
    func insert(_ text: String, at target: Destination?, onReturn: Bool) -> DeliveryResult {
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
    var active: pid_t = 1
    let controller = Dictation(delivery: field, bubble: nil, frontmostPID: { active },
                               inputCount: { clicks }, recorder: { Fixture(samples) })
    try await controller.speech.prepare()
    let runs = Int(environment["DOTTO_RUNS"] ?? "") ?? 100
    for index in 0..<(runs + 6) {
        if index == runs + 4 { await field.ignoreNextEdit() }
        controller.press(uid: nil)
        #expect(controller.phase == .recording)
        try await Task.sleep(for: .milliseconds(145))
        // While recording, navigation still invalidates the target.
        if index == runs { controller.changedFocus(to: nil) }
        if index == runs + 1 { clicks += 1 }
        if index == runs + 5 { active = 2 } // activation notification arrives late
        controller.release()
        controller.release()
        // After release, delivery must receive the original target.
        if index == runs + 2 { controller.changedFocus(to: nil) }
        if index == runs + 3 { clicks += 1 }
        let timeout = ContinuousClock.now.advanced(by: .seconds(10))
        while controller.phase != .idle && ContinuousClock.now < timeout {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(controller.phase == .idle)
    }
    let inserted = await field.insertions
    let skipped = await field.skipped
    #expect(inserted == runs + 2)
    #expect(skipped == 3)
    #expect(await field.unconfirmed == 1)
    #expect(controller.pending != nil)
    controller.clearPending()
    #expect(controller.pending == nil)
    print("Lifecycle completions=\(inserted + skipped + 1) inserted=\(inserted) focusFallback=\(skipped) unconfirmed=1")
}

private actor WindowEditor: TextDelivery {
    static let pid = pid_t.max
    enum Focus { case original, other, away, movedCaret }
    var focus = Focus.original
    var reply = DeliveryResult.changed
    var edits = 0
    var deferred = 0
    func switchTo(_ value: Focus) { focus = value }
    func returnResult(_ value: DeliveryResult) { reply = value }

    func destination(pid: pid_t) -> Destination? {
        guard focus != .away else { return nil }
        let window = AXUIElementCreateApplication(focus == .other ? 43 : 42)
        let field = AXUIElementCreateApplication(44)
        return Destination(pid: Self.pid, window: window, field: field,
            selection: CFRange(location: focus == .movedCaret ? 1 : 0, length: 0),
            role: kAXTextAreaRole, terminal: false, bundleID: "fixture.editor")
    }

    func insert(_ text: String, at target: Destination?, onReturn: Bool) -> DeliveryResult {
        guard let target else { return .manual }
        guard let field = destination(pid: target.pid), target.matches(field) else {
            deferred += 1
            return .awaitingFocus
        }
        #expect(onReturn)
        if reply != .awaitingFocus { edits += 1 }
        return reply
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DOTTO_TEST_WAV"] != nil))
@MainActor func returnToOriginalEditor() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DOTTO_TEST_WAV"])
    let file = try AVAudioFile(forReading: URL(filePath: path))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
    try file.read(into: buffer)
    let data = try #require(buffer.floatChannelData)
    let samples = Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
    let field = WindowEditor()
    let controller = Dictation(delivery: field, bubble: nil, frontmostPID: { WindowEditor.pid },
                               inputCount: { 0 }, recorder: { Fixture(samples) })
    try await controller.speech.prepare()
    func leave() async throws {
        await field.switchTo(.original)
        controller.press(uid: nil)
        try await Task.sleep(for: .milliseconds(150))
        controller.release()
        controller.changedFocus(to: nil)
        await field.switchTo(.away)
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while controller.phase != .idle && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(controller.pending != nil)
    }
    func activate(_ value: WindowEditor.Focus) async throws {
        await field.switchTo(value)
        for _ in 0..<4 { controller.changedFocus(to: WindowEditor.pid) }
        try await Task.sleep(for: .milliseconds(400))
    }

    try await leave()
    try await activate(.other)
    #expect(await field.edits == 0)
    try await activate(.original)
    #expect(await field.edits == 1)
    #expect(controller.pending == nil)

    try await leave()
    try await activate(.movedCaret)
    try await activate(.original)
    #expect(await field.edits == 1)
    #expect(controller.pending != nil)

    try await leave()
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let expected = try #require(controller.pending)
    controller.copyPending(to: board)
    #expect(board.string(forType: .string) == expected)
    #expect(controller.pending == nil)
    try await activate(.original)
    #expect(await field.edits == 1)

    try await leave()
    controller.press(uid: nil)
    controller.cancel()
    try await activate(.original)
    #expect(await field.edits == 1)
    #expect(controller.pending == nil)

    try await leave()
    await field.returnResult(.unconfirmed)
    try await activate(.original)
    try await activate(.original)
    #expect(await field.edits == 2)
    #expect(controller.pending != nil)

    // Losing access stops automation but leaves the only copy recoverable.
    try await leave()
    controller.requireManualCopy()
    try await activate(.original)
    #expect(await field.edits == 2)
    #expect(controller.pending != nil)

    // No activation callback or AX notifications. Simulate Command still
    // being held even after the original field comes back.
    try await leave()
    try await Task.sleep(for: .milliseconds(1250))
    await field.returnResult(.awaitingFocus)
    await field.switchTo(.original)
    try await Task.sleep(for: .milliseconds(1500))
    #expect(await field.edits == 2)
    await field.returnResult(.changed)
    try await Task.sleep(for: .milliseconds(850))
    #expect(controller.pending == nil)
    #expect(await field.edits == 3)
    #expect(await field.deferred == 7)
    controller.clearPending()
}

// Codex can expose the composer as an AXGroup before its selection is ready.
private actor Composer: TextDelivery {
    var misses = 0
    var calls = 0
    var edits = 0
    var moved = false
    private var missingSelection = Set<Int>()
    private var pauseFirst = false
    private var suspended: CheckedContinuation<Void, Never>?
    var lookupStarted: Bool { suspended != nil }
    func finishLookup() {
        suspended?.resume()
        suspended = nil
    }
    func reset(missing: Int = 0, missingSelection: Set<Int> = [], pauseFirst: Bool = false) {
        misses = missing
        calls = 0
        moved = false
        self.missingSelection = missingSelection
        self.pauseFirst = pauseFirst
    }
    func moveCaret() { moved = true }
    func destination(pid: pid_t) async -> Destination? {
        calls += 1
        if pauseFirst && calls == 1 { await withCheckedContinuation { suspended = $0 } }
        guard calls > misses else { return nil }
        let item = AXUIElementCreateApplication(pid)
        let range = missingSelection.contains(calls) ? nil : CFRange(location: moved ? 1 : 0, length: 0)
        return Destination(pid: pid, window: item, field: item,
                           selection: range,
                           role: kAXGroupRole, terminal: false, bundleID: "com.openai.codex", characterCount: 4)
    }
    func insert(_ text: String, at target: Destination?, onReturn: Bool) -> DeliveryResult {
        guard target != nil else { return .manual }
        edits += 1
        return .changed
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["DOTTO_TEST_WAV"] != nil))
@MainActor func delayedComposerAndClicksDuringRecording() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["DOTTO_TEST_WAV"])
    let file = try AVAudioFile(forReading: URL(filePath: path))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
    try file.read(into: buffer)
    let data = try #require(buffer.floatChannelData)
    let samples = Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
    let editor = Composer()
    var clicks: UInt32 = 0
    let controller = Dictation(delivery: editor, bubble: nil, frontmostPID: { 42 },
                               inputCount: { clicks }, recorder: { Fixture(samples) })
    try await controller.speech.prepare()

    func finish() async throws {
        controller.release()
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        while controller.phase != .idle && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(controller.phase == .idle)
    }

    await editor.reset(missing: 2)
    controller.press(uid: nil)
    try await Task.sleep(for: .milliseconds(360))
    try await finish()
    #expect(await editor.calls == 3)
    #expect(await editor.edits == 1)
    #expect(controller.pending == nil)

    await editor.reset()
    controller.press(uid: nil)
    try await Task.sleep(for: .milliseconds(160))
    clicks += 1
    try await finish()
    #expect(await editor.calls == 2)
    #expect(await editor.edits == 2)
    #expect(controller.pending == nil)

    await editor.reset()
    controller.press(uid: nil)
    try await Task.sleep(for: .milliseconds(160))
    clicks += 1
    await editor.moveCaret()
    try await finish()
    #expect(await editor.edits == 2)
    #expect(controller.pending != nil)

    await editor.reset(missing: 10)
    controller.press(uid: nil)
    try await Task.sleep(for: .milliseconds(160))
    clicks += 1
    await editor.reset()
    try await finish()
    #expect(await editor.edits == 2)
    #expect(controller.pending != nil)

    // The first query and the first release check both lack a selection.
    await editor.reset(missingSelection: [1, 3])
    controller.press(uid: nil)
    try await Task.sleep(for: .milliseconds(220))
    clicks += 1
    try await finish()
    #expect(await editor.calls == 4)
    #expect(await editor.edits == 3)
    #expect(controller.pending == nil)

    await editor.reset(pauseFirst: true)
    controller.press(uid: nil)
    try await Task.sleep(for: .milliseconds(170))
    #expect(await editor.lookupStarted)
    controller.release()
    await editor.finishLookup()
    try await finish()
    #expect(await editor.calls == 1)
    #expect(await editor.edits == 4)
    #expect(controller.pending == nil)
    controller.clearPending()
}
