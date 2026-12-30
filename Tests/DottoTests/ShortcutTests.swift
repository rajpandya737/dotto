import CoreGraphics
import Testing
@testable import Dotto

@Test func rapidHoldsAndSideSpecificModifiers() {
    for key in Shortcut.allCases {
        var state = KeyState(shortcut: key)
        for _ in 0..<100 {
            let press: CGEventType = key.side == 0 ? .keyDown : .flagsChanged
            let release: CGEventType = key.side == 0 ? .keyUp : .flagsChanged
            let flags = CGEventFlags(rawValue: key.side)
            #expect(state.handle(press, code: key.rawValue, flags: flags) == .press)
            #expect(state.handle(press, code: key.rawValue, flags: flags, repeatKey: true) == nil)
            #expect(state.handle(release, code: key.rawValue, flags: []) == .release)
            #expect(state.handle(release, code: key.rawValue, flags: []) == nil)
        }
    }
}

@Test func chordsAndSleepCancelOnlyOnce() {
    var state = KeyState(shortcut: .rightOption)
    let right = CGEventFlags(rawValue: Shortcut.rightOption.side)
    let left = CGEventFlags(rawValue: Shortcut.leftOption.side)
    #expect(state.handle(.flagsChanged, code: 58, flags: left) == nil)
    #expect(state.handle(.flagsChanged, code: 61, flags: right.union(left)) == nil)
    #expect(state.handle(.flagsChanged, code: 61, flags: right) == .press)
    #expect(state.handle(.keyDown, code: 7, flags: right) == .cancel)
    #expect(state.handle(.flagsChanged, code: 61, flags: []) == nil)
    #expect(state.handle(.flagsChanged, code: 61, flags: right) == .press)
    #expect(state.reset() == .cancel)
    #expect(state.reset() == nil)
    #expect(state.handle(.flagsChanged, code: 61, flags: right) == .press)
    #expect(state.handle(.flagsChanged, code: 61, flags: []) == .release)
}

@Test func modifierChordWithoutInputMonitoring() {
    var state = KeyState(shortcut: .rightOption)
    let right = CGEventFlags(rawValue: Shortcut.rightOption.side)
    #expect(state.handle(.flagsChanged, code: 61, flags: right, presses: 3) == .press)
    #expect(state.handle(.flagsChanged, code: 61, flags: [], presses: 4) == .cancel)
    #expect(state.handle(.flagsChanged, code: 61, flags: right, presses: 4) == .press)
    #expect(state.handle(.flagsChanged, code: 61, flags: [], presses: 4) == .release)
}
