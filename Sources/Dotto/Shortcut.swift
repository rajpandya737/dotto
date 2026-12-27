import AppKit
import IOKit

/// A listen-only tap limited to modifier changes. Regular keystrokes never
/// reach this process. Left Option remains available to the keyboard layout.
@MainActor
final class Shortcut {
    enum Event: Sendable { case down, up, interrupted }
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var held = false
    private var generation = 0
    var onEvent: ((Event) -> Void)?

    static func rightOptionDown(_ flags: CGEventFlags) -> Bool {
        let right = UInt64(NX_DEVICERALTKEYMASK)
        let left = UInt64(NX_DEVICELALTKEYMASK)
        if flags.rawValue & (left | right) != 0 { return flags.rawValue & right != 0 }
        return flags.contains(.maskAlternate)
    }

    func start() -> Bool {
        guard tap == nil else { return true }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: CGEventMask(1) << CGEventType.flagsChanged.rawValue,
            callback: { _, type, event, info in
                if let info {
                    let listener = Unmanaged<Shortcut>.fromOpaque(info).takeUnretainedValue()
                    let code = event.getIntegerValueField(.keyboardEventKeycode)
                    let flags = event.flags
                    MainActor.assumeIsolated { listener.receive(type, code: code, flags: flags) }
                }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else { return false }
        tap = port
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    private func receive(_ type: CGEventType, code: Int64, flags: CGEventFlags) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            held = false
            generation &+= 1
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            send(.interrupted)
            return
        }
        guard type == .flagsChanged, code == 61 else { return }
        let down = Self.rightOptionDown(flags)
        guard down != held else { return }
        held = down
        send(down ? .down : .up)
    }

    private func send(_ event: Event) {
        // Never do accessibility queries or audio work inside the event tap.
        let current = generation
        DispatchQueue.main.async { [weak self] in
            guard let self, generation == current else { return }
            onEvent?(event)
        }
    }

    func stop() {
        generation &+= 1
        held = false
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
    }
}
