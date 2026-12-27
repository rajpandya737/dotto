import AppKit
import Carbon.HIToolbox
import IOKit
import Testing
@testable import Dotto

@MainActor
struct ShortcutTests {
    private func withShortcut(_ body: @MainActor (Shortcut, UserDefaults) async throws -> Void) async throws {
        let suite = "DottoTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let shortcut = Shortcut(defaults: defaults)
        defer {
            shortcut.stop()
            defaults.removePersistentDomain(forName: suite)
        }
        try await body(shortcut, defaults)
    }

    @Test func selectionSurvivesRestartAndFallsBackToRightOption() async throws {
        try await withShortcut { shortcut, defaults in
            #expect(shortcut.key == .rightOption)
            let other = try #require(TriggerKey.lookup(kVK_RightControl))
            #expect(shortcut.select(other))
            #expect(Shortcut(defaults: defaults).key == other)
            defaults.set(kVK_ANSI_A, forKey: "dictationKeyCode")
            #expect(Shortcut(defaults: defaults).key == .rightOption)
        }
    }

    @Test func modifierSidesRemainIndependent() throws {
        let pairs: [(Int, Int, Int32, Int32, CGEventFlags)] = [
            (kVK_Option, kVK_RightOption, NX_DEVICELALTKEYMASK, NX_DEVICERALTKEYMASK, .maskAlternate),
            (kVK_Control, kVK_RightControl, NX_DEVICELCTLKEYMASK, NX_DEVICERCTLKEYMASK, .maskControl),
            (kVK_Command, kVK_RightCommand, NX_DEVICELCMDKEYMASK, NX_DEVICERCMDKEYMASK, .maskCommand),
            (kVK_Shift, kVK_RightShift, NX_DEVICELSHIFTKEYMASK, NX_DEVICERSHIFTKEYMASK, .maskShift)
        ]
        for (left, right, leftMask, rightMask, flag) in pairs {
            for (code, other, otherMask) in [(left, right, rightMask), (right, left, leftMask)] {
                let key = try #require(TriggerKey.lookup(code))
                let both = CGEventFlags(rawValue: UInt64(leftMask | rightMask))
                let remaining = CGEventFlags(rawValue: UInt64(otherMask))
                #expect(key.modifierState(code: Int64(other), flags: flag) == nil)
                #expect(key.modifierState(code: Int64(code), flags: [flag, both]) == true)
                #expect(key.modifierState(code: Int64(code), flags: [flag, remaining]) == false)
                #expect(key.modifierState(code: Int64(code), flags: flag) == true)
                #expect(key.modifierState(code: Int64(code), flags: []) == false)
            }
        }
    }

    @Test func fnIsSeparateFromFunctionKeys() throws {
        let fn = try #require(TriggerKey.lookup(kVK_Function))
        #expect(fn.modifierState(code: Int64(kVK_Function), flags: .maskSecondaryFn) == true)
        #expect(fn.modifierState(code: Int64(kVK_Function), flags: []) == false)
        #expect(fn.modifierState(code: Int64(kVK_F1), flags: .maskSecondaryFn) == nil)
        let keys = TriggerKey.modifiers + TriggerKey.functionKeys
        #expect(Set(keys.map(\.code)).count == 29)
        #expect(TriggerKey.functionKeys.allSatisfy { $0.isFunctionKey })
        #expect(TriggerKey.lookup(kVK_F20)?.title == "F20")
        #expect(TriggerKey.lookup(kVK_ANSI_A) == nil)
    }

    @Test func oneHoldIgnoresRepeatsAndBlocksRebinding() async throws {
        try await withShortcut { shortcut, _ in
            var events = [Shortcut.Event]()
            shortcut.onEvent = { events.append($0) }
            shortcut.transition(down: true)
            shortcut.transition(down: true)
            #expect(!shortcut.select(TriggerKey.functionKeys[0]))
            shortcut.transition(down: false)
            shortcut.transition(down: false)
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
            #expect(events == [.down, .up])
            #expect(shortcut.select(TriggerKey.functionKeys[0]))
        }
    }

    @Test func pendingEventsCannotFireAfterRebinding() async throws {
        try await withShortcut { shortcut, _ in
            var events = [Shortcut.Event]()
            shortcut.onEvent = { events.append($0) }
            shortcut.transition(down: true)
            shortcut.transition(down: false)
            #expect(shortcut.select(TriggerKey.modifiers[1]))
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
            #expect(events.isEmpty)
        }
    }

    @Test func menuTracksSelectionAndDisablesWhileBusy() throws {
        _ = NSApplication.shared
        let menu = ShortcutMenu()
        let root = try #require(menu.item.submenu)
        let sub = try #require(root.items.last?.submenu)
        let selected = try #require(TriggerKey.lookup(kVK_F8))
        menu.update(selected: selected, available: true)
        #expect(root.items.last?.state == .on)
        #expect(sub.item(withTag: kVK_F8)?.state == .on)
        #expect(root.item(withTag: kVK_RightOption)?.state == .off)
        var chosen: TriggerKey?
        menu.choose = { chosen = $0 }
        root.performActionForItem(at: 0)
        #expect(chosen == .rightOption)
        menu.update(selected: .rightOption, available: false)
        #expect(root.item(withTag: kVK_RightOption)?.state == .on)
        #expect(root.item(withTag: kVK_RightControl)?.isEnabled == false)
        #expect(sub.items.allSatisfy { !$0.isEnabled && $0.state == .off })
    }
}
