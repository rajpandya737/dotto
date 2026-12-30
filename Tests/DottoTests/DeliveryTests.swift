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

@Test @MainActor func clipboardRestorationHonorsNewerCopies() {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.clearContents()
    board.setString("before", forType: .string)
    let saved = Clipboard.snapshot(board)
    board.clearContents()
    board.setString("temporary", forType: .string)
    Clipboard.restore(saved, ifUnchanged: board.changeCount, board: board)
    #expect(board.string(forType: .string) == "before")
    let change = board.changeCount
    board.clearContents()
    board.setString("newer", forType: .string)
    Clipboard.restore(saved, ifUnchanged: change, board: board)
    #expect(board.string(forType: .string) == "newer")
}
