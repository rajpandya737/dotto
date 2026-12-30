import AppKit
import ApplicationServices
import Carbon.HIToolbox

// Neither a successful AX setter nor posting a key event is a delivery receipt.
enum DeliveryResult: Equatable { case changed, unconfirmed, manual }

// AX references are created and read only by the delivery actor.
struct Destination: @unchecked Sendable {
    let pid: pid_t
    let window: AXUIElement
    let field: AXUIElement
    let selection: CFRange?
    let role: String
    let terminal: Bool
    var bundleID: String? = nil

    func sameField(as other: Destination) -> Bool {
        pid == other.pid && CFEqual(window, other.window) && CFEqual(field, other.field) && role == other.role
    }

    func matches(_ other: Destination) -> Bool {
        sameField(as: other) && selection?.location == other.selection?.location
            && selection?.length == other.selection?.length
    }

    // Custom editors, including the Codex composer, can accept AXSelectedText
    // writes without editing the document. Let those apps handle Paste themselves.
    var useDirectEdit: Bool {
        guard !terminal, selection != nil, let bundleID else { return false }
        return ["com.apple.TextEdit", "com.apple.Notes", "com.apple.mail",
                "com.apple.dt.Xcode"].contains(bundleID)
    }

    func observedEdit(_ next: Destination, utf16Count: Int) -> Bool {
        guard sameField(as: next), let before = selection, let after = next.selection,
              before.location >= 0, after.location > before.location, after.length == 0 else { return false }
        return after.location - before.location == utf16Count
    }
}

protocol TextDelivery: Sendable {
    func destination(pid: pid_t) async -> Destination?
    func insert(_ text: String, at target: Destination?) async -> DeliveryResult
}

actor Delivery: TextDelivery {
    private func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
        return result
    }

    private func element(_ parent: AXUIElement, _ key: String) -> AXUIElement? {
        guard let result = attribute(parent, key), CFGetTypeID(result) == AXUIElementGetTypeID()
        else { return nil }
        return (result as! AXUIElement)
    }

    func destination(pid: pid_t) -> Destination? {
        guard !Task.isCancelled, let app = NSRunningApplication(processIdentifier: pid), app.isActive,
              AXIsProcessTrusted() else { return nil }
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.15)
        guard let window = element(root, kAXFocusedWindowAttribute),
              let field = element(root, kAXFocusedUIElementAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(field, 0.15)
        var owner: pid_t = 0
        guard AXUIElementGetPid(field, &owner) == .success, owner == pid,
              let role = attribute(field, kAXRoleAttribute) as? String,
              attribute(field, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
              (attribute(field, "AXProtectedContent") as? Bool) != true else { return nil }
        let terminal = ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty"]
            .contains(app.bundleIdentifier ?? "")
        var selection: CFRange?
        if let item = attribute(field, kAXSelectedTextRangeAttribute), CFGetTypeID(item) == AXValueGetTypeID() {
            var range = CFRange()
            if AXValueGetValue(item as! AXValue, .cfRange, &range) { selection = range }
        }
        guard [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(role)
                || selection != nil || (terminal && role == kAXGroupRole) else { return nil }
        guard app.isActive else { return nil }
        return Destination(pid: pid, window: window, field: field, selection: selection, role: role,
                           terminal: terminal, bundleID: app.bundleIdentifier)
    }

    // Observe only caret metadata. Never read the document or retry an ambiguous edit.
    private func checkEdit(at target: Destination, count: Int) async -> DeliveryResult {
        guard target.selection != nil else { return .unconfirmed }
        for delay in [25, 75, 125] {
            try? await Task.sleep(for: .milliseconds(delay))
            guard let next = destination(pid: target.pid), target.sameField(as: next) else { break }
            if target.observedEdit(next, utf16Count: count) { return .changed }
        }
        return .unconfirmed
    }

    func insert(_ text: String, at target: Destination?) async -> DeliveryResult {
        guard let target, !text.isEmpty, let current = destination(pid: target.pid),
              target.matches(current) else { return .manual }
        var writable = DarwinBoolean(false)
        let key = kAXSelectedTextAttribute as CFString
        if target.useDirectEdit, AXUIElementIsAttributeSettable(target.field, key, &writable) == .success,
           writable.boolValue {
            guard !Task.isCancelled else { return .manual }
            switch AXUIElementSetAttributeValue(target.field, key, text as CFString) {
            case .success: return await checkEdit(at: target, count: text.utf16.count)
            case .attributeUnsupported, .notImplemented: break
            default: return .manual
            }
        }
        guard !Task.isCancelled, CGPreflightPostEventAccess(),
              !text.contains(where: { $0.isNewline && target.terminal }),
              let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        else { return .manual }
        down.flags = .maskCommand
        up.flags = .maskCommand
        let snapshot = await Clipboard.snapshot()
        guard let now = destination(pid: target.pid), target.matches(now), !Task.isCancelled,
              let change = await Clipboard.place(text, expected: snapshot.change, pid: target.pid)
        else { return .manual }
        // Check again after taking pasteboard ownership. Never broadcast Command-V.
        guard let last = destination(pid: target.pid), target.matches(last),
              await Clipboard.unchanged(change), !Task.isCancelled,
              CGEventSource.flagsState(.combinedSessionState)
                .intersection([.maskAlternate, .maskCommand, .maskControl, .maskShift]).isEmpty
        else {
            await Clipboard.restore(snapshot, ifUnchanged: change)
            return .manual
        }
        down.postToPid(target.pid)
        up.postToPid(target.pid)
        if snapshot.items != nil {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(650))
                Clipboard.restore(snapshot, ifUnchanged: change)
            }
        }
        return await checkEdit(at: target, count: text.utf16.count)
    }
}

@MainActor
enum Clipboard {
    struct Saved: Sendable {
        let change: Int
        let items: [[String: Data]]?
    }

    static func snapshot(_ board: NSPasteboard = .general) -> Saved {
        let count = board.changeCount
        let unavailable = Saved(change: count, items: nil)
        // Reading protected clipboard data would introduce another permission prompt.
        if #available(macOS 15.4, *), board.accessBehavior != .alwaysAllow { return unavailable }
        guard let originals = board.pasteboardItems, originals.count <= 12 else { return unavailable }
        var result = [[String: Data]]()
        var remaining = 2 * 1024 * 1024
        for item in originals {
            var copy = [String: Data]()
            for type in item.types {
                guard let data = item.data(forType: type), data.count <= remaining else { return unavailable }
                copy[type.rawValue] = data
                remaining -= data.count
            }
            result.append(copy)
        }
        return Saved(change: count, items: result)
    }

    static func place(_ text: String, expected: Int, pid: pid_t) -> Int? {
        let board = NSPasteboard.general
        guard !Task.isCancelled, board.changeCount == expected,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return nil }
        board.prepareForNewContents(with: .currentHostOnly)
        guard board.setString(text, forType: .string) else { return nil }
        return board.changeCount
    }

    static func unchanged(_ count: Int) -> Bool { NSPasteboard.general.changeCount == count }

    static func restore(_ saved: Saved, ifUnchanged change: Int, board: NSPasteboard = .general) {
        guard let copies = saved.items, board.changeCount == change else { return }
        let items = copies.map { copy in
            let item = NSPasteboardItem()
            for (type, data) in copy { item.setData(data, forType: .init(type)) }
            return item
        }
        board.clearContents()
        if !items.isEmpty { board.writeObjects(items) }
    }
}
