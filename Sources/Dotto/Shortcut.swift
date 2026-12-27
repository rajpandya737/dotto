import AppKit
import Carbon.HIToolbox

/// Modifiers use a listen-only flags tap. For an F-key, register just that
/// key with macOS instead of subscribing to every keyDown and keyUp.
@MainActor
final class Shortcut {
    enum Event: Equatable, Sendable { case down, up, interrupted }

    private let defaults: UserDefaults
    private(set) var key: TriggerKey
    private(set) var held = false
    private var generation: UInt32 = 0
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private static let signature: OSType = 0x4474746F // Dtto
    var onEvent: ((Event) -> Void)?
    var isActive: Bool { tap != nil || hotKey != nil }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        key = .load(from: defaults)
    }

    /// Only commit a live change if the new key can be registered.
    func select(_ candidate: TriggerKey) -> Bool {
        guard !held else { return false }
        guard candidate != key else { return true }
        if isActive && (key.isFunctionKey || candidate.isFunctionKey) {
            let previous = key
            stop()
            key = candidate
            guard start() else {
                key = previous
                _ = start()
                return false
            }
        } else {
            // All modifier choices share the same flags-only tap.
            generation &+= 1
            key = candidate
        }
        key.save(to: defaults)
        return true
    }

    func start() -> Bool {
        guard !isActive else { return true }
        return key.isFunctionKey ? registerFunctionKey() : observeModifiers()
    }

    private func observeModifiers() -> Bool {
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

    private func registerFunctionKey() -> Bool {
        let target = GetApplicationEventTarget()
        let events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let status = InstallEventHandler(target, { _, event, info in
            guard let event, let info else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                    EventParamType(typeEventHotKeyID), nil,
                                    MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr
            else { return OSStatus(eventNotHandledErr) }
            let listener = Unmanaged<Shortcut>.fromOpaque(info).takeUnretainedValue()
            let down = GetEventKind(event) == kEventHotKeyPressed
            return MainActor.assumeIsolated {
                guard id.signature == Shortcut.signature, id.id == listener.generation else {
                    return OSStatus(eventNotHandledErr)
                }
                listener.transition(down: down)
                return noErr
            }
        }, events.count, events, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return false }
        let id = EventHotKeyID(signature: Self.signature, id: generation)
        guard RegisterEventHotKey(UInt32(key.code), 0, id, target,
                                  OptionBits(kEventHotKeyExclusive), &hotKey) == noErr else {
            stop()
            return false
        }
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
        guard type == .flagsChanged, let down = key.modifierState(code: code, flags: flags) else { return }
        transition(down: down)
    }

    func transition(down: Bool) {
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
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        source = nil
        tap = nil
        hotKey = nil
        handler = nil
    }
}
