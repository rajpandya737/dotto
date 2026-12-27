import AppKit
import Testing
@testable import Dotto

@MainActor
struct InputDeviceTests {
    private let builtIn = InputDevice(uid: "internal", name: "Built-in Mic")
    private let usb = InputDevice(uid: "usb", name: "USB Mic")

    private func withMenu(_ body: (InputDeviceMenu, NSMenu, UserDefaults) throws -> Void) throws {
        _ = NSApplication.shared
        let suite = "DottoInputs.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let picker = InputDeviceMenu(defaults: defaults)
        picker.update([builtIn, usb])
        let menu = try #require(picker.item.submenu)
        try body(picker, menu, defaults)
    }

    @Test func choiceSurvivesRestartAndCanReturnToSystemDefault() throws {
        try withMenu { picker, menu, defaults in
            #expect(picker.selected == nil)
            #expect(menu.item(at: 0)?.state == .on)
            picker.choose = { [weak picker] device in picker?.select(device) }
            menu.performActionForItem(at: menu.indexOfItem(withTitle: usb.name))
            #expect(picker.selected == usb)
            #expect(InputDeviceMenu(defaults: defaults).selected == usb)
            #expect(menu.items.filter { $0.state == .on }.map(\.title) == [usb.name])
            menu.performActionForItem(at: 0)
            #expect(InputDeviceMenu(defaults: defaults).selected == nil)
            #expect(menu.item(at: 0)?.state == .on)
        }
    }

    @Test func disconnectedDeviceDoesNotSelectAnotherMicWithSameName() throws {
        try withMenu { picker, menu, _ in
            picker.select(usb)
            picker.update([InputDevice(uid: "another", name: usb.name)])
            let checked = try #require(menu.items.first { $0.state == .on })
            #expect(checked.title.contains("unavailable"))
            #expect(!checked.isEnabled)
            #expect(menu.item(withTitle: usb.name)?.state == .off)
            #expect(menu.item(at: 0)?.state == .off)
            #expect(picker.selected == usb)
            let renamed = InputDevice(uid: usb.uid, name: "Studio Mic")
            picker.update([renamed, builtIn])
            #expect(menu.items.filter { $0.state == .on }.map(\.title) == [renamed.name])
            #expect(menu.item(withTitle: renamed.name)?.isEnabled == true)
        }
    }

    @Test func canChooseDefaultWithoutHardwareAndCannotChangeDuringCapture() throws {
        try withMenu { picker, menu, _ in
            picker.select(usb)
            picker.update([])
            #expect(menu.item(at: 0)?.isEnabled == true)
            picker.refresh(available: false)
            picker.update([builtIn])
            #expect(menu.items.filter { !$0.isSeparatorItem }.allSatisfy { !$0.isEnabled })
        }
    }

    @Test func unknownUIDIsRejectedBeforeOpeningTheMicrophone() throws {
        let missing = InputDevice(uid: UUID().uuidString, name: "Disconnected")
        #expect(throws: MicError.unavailable) { try missing.resolve() }
    }
}
