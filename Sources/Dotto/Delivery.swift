import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Remember the exact window and field, without reading their contents.
@MainActor
struct Destination {
    let pid: pid_t
    private let window: AXUIElement
    private let field: AXUIElement?

    private static func element(_ app: AXUIElement, _ name: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, name as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func current() -> Destination? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid != ProcessInfo.processInfo.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        guard let window = element(app, kAXFocusedWindowAttribute) else { return nil }
        let field = element(app, kAXFocusedUIElementAttribute)
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return nil }
        return Destination(pid: pid, window: window, field: field)
    }

    private func matches(_ current: Destination?) -> Bool {
        guard let current, pid == current.pid, CFEqual(window, current.window) else { return false }
        switch (field, current.field) {
        case (nil, nil): return true
        case let (first?, second?): return CFEqual(first, second)
        default: return false
        }
    }

    enum Outcome { case sent, copied, unavailable }

    static func deliver(_ text: String, to target: Destination?,
                        board pb: NSPasteboard = .general) -> Outcome {
        guard !text.isEmpty else { return .unavailable }
        pb.prepareForNewContents(with: .currentHostOnly)
        guard pb.setString(text, forType: .string) else { return .unavailable }
        let change = pb.changeCount
        guard pb.string(forType: .string) == text, pb.changeCount == change else { return .unavailable }
        guard let target, CGPreflightPostEventAccess(), AXIsProcessTrusted(),
              let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        else { return .copied }
        down.flags = .maskCommand
        up.flags = .maskCommand
        guard target.matches(current()),
              CGEventSource.flagsState(.combinedSessionState)
                .intersection([.maskAlternate, .maskCommand, .maskShift, .maskControl]).isEmpty,
              pb.changeCount == change else { return .copied }
        down.postToPid(target.pid)
        up.postToPid(target.pid)
        return .sent
    }
}
