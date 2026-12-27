import Carbon.HIToolbox
import CoreGraphics
import IOKit
import Foundation

struct TriggerKey: Equatable, Sendable {
    let code: Int
    let title: String
    private let flag: CGEventFlags
    private let side: UInt64
    private let eitherSide: UInt64

    private init(_ code: Int, _ title: String, _ flag: CGEventFlags = [],
                 _ side: Int32 = 0, _ opposite: Int32 = 0) {
        self.code = code
        self.title = title
        self.flag = flag
        self.side = UInt64(side)
        eitherSide = UInt64(side | opposite)
    }

    static let rightOption = TriggerKey(kVK_RightOption, "Right Option", .maskAlternate,
                                       NX_DEVICERALTKEYMASK, NX_DEVICELALTKEYMASK)
    static let modifiers: [Self] = [
        rightOption,
        Self(kVK_Option, "Left Option", .maskAlternate, NX_DEVICELALTKEYMASK, NX_DEVICERALTKEYMASK),
        Self(kVK_RightControl, "Right Control", .maskControl, NX_DEVICERCTLKEYMASK, NX_DEVICELCTLKEYMASK),
        Self(kVK_Control, "Left Control", .maskControl, NX_DEVICELCTLKEYMASK, NX_DEVICERCTLKEYMASK),
        Self(kVK_RightShift, "Right Shift", .maskShift, NX_DEVICERSHIFTKEYMASK, NX_DEVICELSHIFTKEYMASK),
        Self(kVK_Shift, "Left Shift", .maskShift, NX_DEVICELSHIFTKEYMASK, NX_DEVICERSHIFTKEYMASK),
        Self(kVK_RightCommand, "Right Command", .maskCommand, NX_DEVICERCMDKEYMASK, NX_DEVICELCMDKEYMASK),
        Self(kVK_Command, "Left Command", .maskCommand, NX_DEVICELCMDKEYMASK, NX_DEVICERCMDKEYMASK),
        Self(kVK_Function, "Fn / Globe", .maskSecondaryFn)
    ]
    static let functionKeys = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20
    ].enumerated().map { TriggerKey($0.element, "F\($0.offset + 1)") }

    var isFunctionKey: Bool { flag.isEmpty }

    static func lookup(_ code: Int) -> Self? {
        modifiers.first { $0.code == code } ?? functionKeys.first { $0.code == code }
    }

    static func load(from defaults: UserDefaults) -> Self {
        lookup(defaults.integer(forKey: "dictationKeyCode")) ?? .rightOption
    }

    func save(to defaults: UserDefaults) {
        defaults.set(code, forKey: "dictationKeyCode")
    }

    // The aggregate flag can stay set after release if the other side is held.
    func modifierState(code: Int64, flags: CGEventFlags) -> Bool? {
        guard code == self.code, !isFunctionKey else { return nil }
        if flags.rawValue & eitherSide != 0 { return flags.rawValue & side != 0 }
        return flags.contains(flag)
    }
}
