import AppKit
import Testing
@testable import Dotto

@Test func changedDestinationRefusesInsertion() async {
    let field = AXUIElementCreateApplication(1)
    let window = AXUIElementCreateApplication(2)
    let other = AXUIElementCreateApplication(3)
    func target(pid: pid_t = 1, area: AXUIElement = field, parent: AXUIElement = window, offset: Int = 0) -> Destination {
        Destination(pid: pid, window: parent, field: area, selection: CFRange(location: offset, length: 0),
                    role: kAXTextAreaRole, terminal: false)
    }
    let current = target()
    #expect(current.matches(target()))
    #expect(!current.matches(target(pid: 2)))
    #expect(!current.matches(target(area: other)))
    #expect(!current.matches(target(parent: other)))
    #expect(!current.matches(target(offset: 1)))
    let delivery = Delivery()
    #expect(await delivery.insert("example", at: nil) == .manual)
}

@Test @MainActor func clipboardRestorationHonorsNewerCopies() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let clipboard = Clipboard(board)
    board.clearContents()
    board.setString("before", forType: .string)
    let saved = try #require(clipboard.snapshot())
    let first = try #require(clipboard.stage("temporary", replacing: saved))
    #expect(board.string(forType: .string) == "temporary")
    #expect(clipboard.finishPaste(.changed, change: first) == .changed)
    #expect(board.string(forType: .string) == "before")

    let current = try #require(clipboard.snapshot())
    let second = try #require(clipboard.stage("again", replacing: current))
    #expect(board.string(forType: .string) == "again")
    board.clearContents()
    board.setString("newer", forType: .string)
    _ = clipboard.finishPaste(.changed, change: second)
    clipboard.expire(second)
    #expect(board.string(forType: .string) == "newer")
}

@Test @MainActor func queuedPasteKeepsItsOwnDictation() async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let clipboard = Clipboard(board)
    board.clearContents()
    try #require(board.setString("https://example.invalid/old-link", forType: .string))
    let saved = try #require(clipboard.snapshot())
    let first = try #require(clipboard.stage("First dictation", replacing: saved))
    let editor = Task { @MainActor in
        try await Task.sleep(for: .milliseconds(850))
        return board.string(forType: .string)
    }
    #expect(clipboard.finishPaste(.unconfirmed, change: first) == .unconfirmed)
    // Neither another automatic paste nor an unrelated caret change can
    // replace the text before the queued editor has read it.
    #expect(clipboard.snapshot() == nil)
    #expect(clipboard.finishPaste(.changed, change: first) == .unconfirmed)
    let pasted = try await editor.value
    #expect(pasted == "First dictation")
    let original = try #require(clipboard.snapshot())
    let second = try #require(clipboard.stage("Second dictation", replacing: original))
    clipboard.expire(first)
    #expect(board.string(forType: .string) == "Second dictation")
    #expect(clipboard.finishPaste(.changed, change: second) == .changed)
    #expect(board.string(forType: .string) == "https://example.invalid/old-link")
}

@Test @MainActor func cancelledPasteCanStillBeReadUntilExpiry() async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let clipboard = Clipboard(board)
    board.clearContents()
    board.setString("before", forType: .string)
    let saved = try #require(clipboard.snapshot())
    let change = try #require(clipboard.stage("delayed", replacing: saved))
    let editor = Task { @MainActor in
        try await Task.sleep(for: .milliseconds(50))
        return board.string(forType: .string)
    }
    let confirmation = Task { @MainActor in
        do { try await Task.sleep(for: .seconds(2)) } catch {}
        return clipboard.finishPaste(.changed, change: change)
    }
    await Task.yield()
    confirmation.cancel()
    #expect(await confirmation.value == .unconfirmed)
    let pasted = try await editor.value
    #expect(pasted == "delayed")
    clipboard.expire(change)
    #expect(board.string(forType: .string) == nil)
}

@Test func confirmingPasteChecksReplacementSizeWhenAvailable() {
    let item = AXUIElementCreateApplication(getpid())
    func field(_ location: Int, _ length: Int, count: Int?) -> Destination {
        Destination(pid: getpid(), window: item, field: item,
                    selection: CFRange(location: location, length: length), role: kAXTextAreaRole,
                    terminal: false, bundleID: "com.openai.codex", characterCount: count)
    }
    let original = field(3, 2, count: 12)
    let count = "a🌳b".utf16.count
    #expect(!original.observedEdit(field(7, 0, count: 12), utf16Count: count))
    #expect(!original.observedEdit(field(7, 0, count: nil), utf16Count: count))
    #expect(original.observedEdit(field(7, 0, count: 14), utf16Count: count))
}

@Test func codexAlwaysUsesPasteEvenWithAnEditableSelection() {
    let item = AXUIElementCreateApplication(getpid())
    var destination = Destination(pid: getpid(), window: item, field: item,
        selection: CFRange(location: 7, length: 3), role: kAXTextAreaRole,
        terminal: false, bundleID: "com.openai.codex")
    #expect(!destination.useDirectEdit)
    destination.bundleID = "com.microsoft.VSCode"
    #expect(!destination.useDirectEdit)
    destination.bundleID = "com.apple.Safari"
    #expect(!destination.useDirectEdit)
    destination.bundleID = nil
    #expect(!destination.useDirectEdit)
    destination.bundleID = "com.apple.TextEdit"
    #expect(destination.useDirectEdit)
}

@Test func anAcknowledgementIsNotEvidenceOfAnEdit() {
    let item = AXUIElementCreateApplication(getpid())
    func target(_ location: Int, length: Int = 0, pid: pid_t = getpid()) -> Destination {
        Destination(pid: pid, window: item, field: item,
            selection: CFRange(location: location, length: length),
            role: kAXTextAreaRole, terminal: false, bundleID: "com.openai.codex")
    }
    let before = target(10, length: 5)
    let count = "a🌳b".utf16.count
    #expect(!before.observedEdit(before, utf16Count: count))
    #expect(!before.observedEdit(target(13), utf16Count: count))
    #expect(!before.observedEdit(target(14, length: 1), utf16Count: count))
    #expect(!before.observedEdit(target(14, pid: 0), utf16Count: count))
    #expect(before.observedEdit(target(14), utf16Count: count))
}

@Test func backgroundEditsNeedTheSameDocumentAndSelection() {
    let item = AXUIElementCreateApplication(getpid())
    let target = Destination(pid: getpid(), window: item, field: item,
        selection: CFRange(location: 3, length: 1), role: kAXTextAreaRole, terminal: false,
        bundleID: "com.apple.TextEdit", characterCount: 14, document: "file:///one.txt")
    #expect(target.useDirectEdit)
    #expect(target.canResume)
    var changed = target
    #expect(target.canEditInBackground)
    changed.document = nil
    #expect(!changed.canEditInBackground)
    changed = target
    changed.characterCount = nil
    #expect(!changed.canEditInBackground)
    changed.characterCount = 16
    #expect(!target.matches(changed))
    changed = target
    changed.document = "file:///two.txt"
    #expect(!target.matches(changed))
    changed = target
    changed.bundleID = "com.openai.codex"
    #expect(!target.sameField(as: changed))
    #expect(!changed.useDirectEdit)
    #expect(changed.canResume)
    for range in [nil, CFRange(location: -1, length: 0), CFRange(location: 3, length: -1)] {
        let uncertain = Destination(pid: getpid(), window: item, field: item, selection: range,
                                    role: kAXTextAreaRole, terminal: false, bundleID: "com.apple.TextEdit")
        #expect(!uncertain.canResume)
        #expect(!uncertain.useDirectEdit)
    }
    let terminal = Destination(pid: getpid(), window: item, field: item, selection: target.selection,
                               role: kAXTextAreaRole, terminal: true)
    #expect(!terminal.canResume)
}
