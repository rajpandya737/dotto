import AppKit
import Carbon.HIToolbox
import IOKit.hidsystem

enum Shortcut: Int, CaseIterable, Sendable {
    case rightOption = 61, leftOption = 58, rightControl = 62, leftControl = 59
    case rightShift = 60, leftShift = 56, rightCommand = 54, leftCommand = 55
    case fn = 63
    case f1 = 122, f2 = 120, f3 = 99, f4 = 118
    case f5 = 96, f6 = 97, f7 = 98, f8 = 100, f9 = 101, f10 = 109, f11 = 103, f12 = 111
    case f13 = 105, f14 = 107, f15 = 113, f16 = 106, f17 = 64, f18 = 79, f19 = 80, f20 = 90

    var name: String {
        switch self {
        case .fn: "Fn / Globe"
        case .rightOption: "Right Option"
        case .leftOption: "Left Option"
        case .rightControl: "Right Control"
        case .leftControl: "Left Control"
        case .rightShift: "Right Shift"
        case .leftShift: "Left Shift"
        case .rightCommand: "Right Command"
        case .leftCommand: "Left Command"
        default: String(describing: self).uppercased()
        }
    }

    var side: UInt64 {
        switch self {
        case .fn: CGEventFlags.maskSecondaryFn.rawValue
        case .rightOption: UInt64(NX_DEVICERALTKEYMASK)
        case .leftOption: UInt64(NX_DEVICELALTKEYMASK)
        case .rightControl: UInt64(NX_DEVICERCTLKEYMASK)
        case .leftControl: UInt64(NX_DEVICELCTLKEYMASK)
        case .rightShift: UInt64(NX_DEVICERSHIFTKEYMASK)
        case .leftShift: UInt64(NX_DEVICELSHIFTKEYMASK)
        case .rightCommand: UInt64(NX_DEVICERCMDKEYMASK)
        case .leftCommand: UInt64(NX_DEVICELCMDKEYMASK)
        default: 0
        }
    }
}

struct KeyState {
    enum Signal { case press, release, cancel }
    var shortcut: Shortcut
    private(set) var down = false
    private var presses: UInt32 = 0
    init(shortcut: Shortcut) { self.shortcut = shortcut }
    private static let modifiers = Shortcut.allCases.reduce(UInt64(0)) { $0 | $1.side }

    mutating func reset() -> Signal? {
        defer { down = false }
        return down ? .cancel : nil
    }

    mutating func handle(_ type: CGEventType, code: Int, flags: CGEventFlags, repeatKey: Bool = false, presses: UInt32 = 0) -> Signal? {
        guard !repeatKey else { return nil }
        let selected = shortcut.side
        // macOS also sets SecondaryFn for some function-key events.
        let ignored = shortcut == .fn ? UInt64(0) : CGEventFlags.maskSecondaryFn.rawValue
        let modifiers = flags.rawValue & Self.modifiers & ~ignored
        if code == shortcut.rawValue {
            let pressed: Bool
            if selected == 0 {
                guard type == .keyDown || type == .keyUp else { return nil }
                pressed = type == .keyDown
            } else {
                guard type == .flagsChanged else { return nil }
                pressed = modifiers & selected != 0
            }
            if !pressed {
                guard down else { return nil }
                down = false
                return selected != 0 && presses != self.presses ? .cancel : .release
            }
            guard !down, modifiers == selected else { return nil }
            self.presses = presses
            down = true
            return .press
        }
        // Do not consume keystrokes. A chord is an ordinary shortcut, never dictation.
        if down && (type == .keyDown || type == .flagsChanged) { return reset() }
        return nil
    }
}

@MainActor
final class Keyboard {
    var onSignal: (KeyState.Signal) -> Void = { _ in }
    private var state = KeyState(shortcut: .rightOption)
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var port: CFMachPort?
    private var source: CFRunLoopSource?

    func select(_ shortcut: Shortcut) {
        let restart = active
        stop()
        state = KeyState(shortcut: shortcut)
        if restart { start() }
    }

    var active: Bool {
        if state.shortcut.side == 0 { return hotKey != nil && handler != nil }
        guard let port, CFMachPortIsValid(port) else { return false }
        return CGEvent.tapIsEnabled(tap: port)
    }

    @discardableResult func start() -> Bool {
        if active { return true }
        stop()
        // macOS 27 can strip keyDown and keyUp from an otherwise working tap.
        // Register just the chosen function key, or observe only modifier changes.
        if state.shortcut.side == 0 { return registerFunctionKey() }
        let mask = CGEventMask(1) << CGEventType.flagsChanged.rawValue
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, context in
                if let context {
                    let keyboard = Unmanaged<Keyboard>.fromOpaque(context).takeUnretainedValue()
                    MainActor.assumeIsolated { keyboard.receive(type, event) }
                }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        self.source = source
        port = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return active
    }

    private func registerFunctionKey() -> Bool {
        let target = GetApplicationEventTarget()
        var types = [UInt32(kEventHotKeyPressed), UInt32(kEventHotKeyReleased)].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: $0)
        }
        let result = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size,
                nil, &id) == noErr, id.signature == 0x4474746F else { return OSStatus(eventNotHandledErr) }
            let code = Int(id.id)
            let down = GetEventKind(event) == kEventHotKeyPressed
            let keyboard = Unmanaged<Keyboard>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                guard code == keyboard.state.shortcut.rawValue else { return }
                if let signal = keyboard.state.handle(down ? .keyDown : .keyUp, code: code, flags: []) {
                    keyboard.onSignal(signal)
                }
            }
            return noErr
        }, 2, &types, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard result == noErr else { return false }
        let key = UInt32(state.shortcut.rawValue)
        let id = EventHotKeyID(signature: 0x4474746F, id: key)
        guard RegisterEventHotKey(key, 0, id, target, 0, &hotKey) == noErr else {
            stop()
            return false
        }
        return true
    }

    func reset() {
        if let signal = state.reset() { onSignal(signal) }
    }

    func stop() {
        reset()
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        source = nil
        port = nil
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            reset()
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return
        }
        // Two counter snapshots detect chords without observing what was typed.
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        guard state.down || code == state.shortcut.rawValue else { return }
        let presses = CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown)
        if let signal = state.handle(type, code: code,
                                     flags: event.flags, presses: presses) {
            onSignal(signal)
        }
    }
}
