import AppKit
import ApplicationServices
import Carbon.HIToolbox

// Neither a successful AX setter nor posting a key event is a delivery receipt.
// awaitingFocus permits a later attempt because nothing has been sent yet.
enum DeliveryResult: Equatable { case changed, unconfirmed, manual, awaitingFocus }

// AX references are created and read only by the delivery actor.
struct Destination: @unchecked Sendable {
    let pid: pid_t
    let window: AXUIElement
    let field: AXUIElement
    let selection: CFRange?
    let role: String
    let terminal: Bool
    var bundleID: String? = nil
    var characterCount: Int? = nil
    var document: String? = nil

    func sameField(as other: Destination) -> Bool {
        pid == other.pid && bundleID == other.bundleID && CFEqual(window, other.window)
            && CFEqual(field, other.field) && role == other.role && document == other.document
    }

    func matches(_ other: Destination) -> Bool {
        sameField(as: other) && characterCount == other.characterCount
            && selection?.location == other.selection?.location
            && selection?.length == other.selection?.length
    }

    var canResume: Bool {
        guard !terminal, let selection, selection.location >= 0, selection.length >= 0 else { return false }
        guard let characterCount else { return true }
        return selection.location <= characterCount && selection.length <= characterCount - selection.location
    }

    // Custom editors, including the Codex composer, can accept AXSelectedText
    // writes without editing the document. Let those apps handle Paste themselves.
    var useDirectEdit: Bool {
        guard canResume, let bundleID else { return false }
        return ["com.apple.TextEdit", "com.apple.Notes", "com.apple.mail",
                "com.apple.dt.Xcode"].contains(bundleID)
    }

    var canEditInBackground: Bool {
        useDirectEdit && characterCount != nil && document?.isEmpty == false
    }

    func observedEdit(_ next: Destination, utf16Count: Int) -> Bool {
        guard sameField(as: next), let before = selection, let after = next.selection,
              before.location >= 0, before.length >= 0, after.location > before.location,
              after.length == 0, after.location - before.location == utf16Count else { return false }
        // A cursor move alone can look like a paste. Check the size of the
        // replacement too whenever the editor reported a character count.
        guard let oldCount = characterCount else { return true }
        guard let newCount = next.characterCount, before.length <= oldCount,
              utf16Count <= newCount else { return false }
        return oldCount - before.length == newCount - utf16Count
    }
}

protocol TextDelivery: Sendable {
    func destination(pid: pid_t) async -> Destination?
    func insert(_ text: String, at target: Destination?, onReturn: Bool) async -> DeliveryResult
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
        let target = inspect(app: app, window: window, field: field)
        return app.isActive ? target : nil
    }

    private func inspect(app: NSRunningApplication, window: AXUIElement, field: AXUIElement) -> Destination? {
        let pid = app.processIdentifier
        AXUIElementSetMessagingTimeout(field, 0.15)
        AXUIElementSetMessagingTimeout(window, 0.15)
        var owner: pid_t = 0
        guard AXUIElementGetPid(field, &owner) == .success, owner == pid,
              let role = attribute(field, kAXRoleAttribute) as? String,
              attribute(field, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
              (attribute(field, "AXProtectedContent") as? Bool) != true else { return nil }
        let terminal = ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty"]
            .contains(app.bundleIdentifier ?? "")
        // Keep the exact identifier only for this hold and its short recovery
        // window. A missing identifier disallows background writes.
        let document = attribute(window, kAXDocumentAttribute) as? String
        let count = attribute(field, kAXNumberOfCharactersAttribute) as? Int
        // Read the selection last so a direct write uses the freshest range.
        var selection: CFRange?
        if let item = attribute(field, kAXSelectedTextRangeAttribute), CFGetTypeID(item) == AXValueGetTypeID() {
            var range = CFRange()
            if AXValueGetValue(item as! AXValue, .cfRange, &range) { selection = range }
        }
        guard [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(role)
                || selection != nil || (terminal && role == kAXGroupRole) else { return nil }
        return Destination(pid: pid, window: window, field: field, selection: selection, role: role,
                           terminal: terminal, bundleID: app.bundleIdentifier,
                           characterCount: count, document: document)
    }

    // Resolve the retained element itself. Never search another window for a
    // similar-looking replacement or move focus to make an edit possible.
    private func original(_ target: Destination) -> Destination? {
        guard !Task.isCancelled, AXIsProcessTrusted(),
              let app = NSRunningApplication(processIdentifier: target.pid), !app.isTerminated,
              let window = element(target.field, kAXWindowAttribute), CFEqual(window, target.window)
        else { return nil }
        return inspect(app: app, window: window, field: target.field)
    }

    private func away(_ target: Destination) -> DeliveryResult {
        guard !Task.isCancelled, target.canResume, AXIsProcessTrusted(),
              let app = NSRunningApplication(processIdentifier: target.pid),
              !app.isTerminated, app.bundleIdentifier == target.bundleID else { return .manual }
        return .awaitingFocus
    }

    private func leftWindow(_ target: Destination) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: target.pid), !app.isTerminated else { return false }
        if !app.isActive { return true }
        let root = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(root, 0.15)
        guard let window = element(root, kAXFocusedWindowAttribute) else { return false }
        return !CFEqual(window, target.window)
    }

    private static var modifiersReleased: Bool {
        CGEventSource.flagsState(.combinedSessionState)
            .intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl]).isEmpty
    }

    // A busy editor can process Command-V well after the event was posted.
    // Only poll metadata. The deadline ends observation, never authorizes a restore.
    private func checkEdit(at target: Destination, count: Int, postedPaste: Bool = false) async -> DeliveryResult {
        guard target.selection != nil else { return .unconfirmed }
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        let delays = postedPaste ? [25, 75, 125, 200, 300, 350, 400, 500] : [25, 75, 125]
        for delay in delays {
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { break }
            guard !Task.isCancelled, ContinuousClock.now <= deadline else { break }
            guard let next = original(target) ?? destination(pid: target.pid) else { continue }
            guard target.sameField(as: next) else { break }
            if target.observedEdit(next, utf16Count: count) { return .changed }
        }
        return .unconfirmed
    }

    func insert(_ text: String, at target: Destination?, onReturn: Bool = false) async -> DeliveryResult {
        guard let target, !text.isEmpty, !Task.isCancelled else { return .manual }
        let current = destination(pid: target.pid)
        let focused = current.map(target.matches) == true
        if let current, target.sameField(as: current), !focused { return .manual }
        // A different field in the same window may mean a new tab, document
        // or chat. Do not edit it or a hidden control behind it.
        if !focused && (onReturn || !target.canEditInBackground || !leftWindow(target)) { return away(target) }
        var writable = DarwinBoolean(false)
        let key = kAXSelectedTextAttribute as CFString
        if !onReturn, target.useDirectEdit, AXUIElementIsAttributeSettable(target.field, key, &writable) == .success,
           writable.boolValue {
            guard let pinned = focused ? destination(pid: target.pid) : original(target) else { return away(target) }
            guard target.matches(pinned), !Task.isCancelled else { return .manual }
            switch AXUIElementSetAttributeValue(target.field, key, text as CFString) {
            case .success: return await checkEdit(at: target, count: text.utf16.count)
            case .attributeUnsupported, .notImplemented: break
            default: return .unconfirmed
            }
        }
        guard focused else { return away(target) }
        guard Self.modifiersReleased else { return away(target) }
        guard !Task.isCancelled, CGPreflightPostEventAccess(),
              !text.contains(where: { $0.isNewline && target.terminal })
        else { return .manual }
        let snapshot = await Clipboard.snapshot()
        guard let now = destination(pid: target.pid), target.matches(now) else { return away(target) }
        guard !Task.isCancelled, let change = await Clipboard.place(text, expected: snapshot.change, pid: target.pid)
        else {
            return NSRunningApplication(processIdentifier: target.pid)?.isActive == false ? away(target) : .manual
        }
        // Check again after taking pasteboard ownership. Never broadcast Command-V.
        guard let last = destination(pid: target.pid), target.matches(last) else {
            await Clipboard.restore(snapshot, ifUnchanged: change)
            return away(target)
        }
        if let failure = await Self.submitPaste(to: target.pid, change: change) {
            await Clipboard.restore(snapshot, ifUnchanged: change)
            return failure == .awaitingFocus ? away(target) : failure
        }
        let result = await checkEdit(at: target, count: text.utf16.count, postedPaste: true)
        await Clipboard.finishPaste(result, restoring: snapshot, ifUnchanged: change)
        return result
    }

    // A deferred delivery only uses this path. Copy, expiry and a new hold
    // cancel it on the same actor, with no suspension between check and post.
    @MainActor private static func submitPaste(to pid: pid_t, change: Int) -> DeliveryResult? {
        guard !Task.isCancelled, Clipboard.unchanged(change), CGPreflightPostEventAccess(),
              let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        else { return .manual }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid, modifiersReleased
        else { return .awaitingFocus }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(pid)
        up.postToPid(pid)
        return nil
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
        let owned = board.prepareForNewContents(with: .currentHostOnly)
        guard board.setString(text, forType: .string), board.changeCount == owned else { return nil }
        return owned
    }

    static func unchanged(_ count: Int) -> Bool { NSPasteboard.general.changeCount == count }

    // A posted key can still be queued after a timeout or cancellation. Leave
    // the dictation in place for that read and never send a second paste.
    static func finishPaste(_ result: DeliveryResult, restoring saved: Saved, ifUnchanged change: Int,
                            board: NSPasteboard = .general) {
        guard result == .changed, !Task.isCancelled else { return }
        restore(saved, ifUnchanged: change, board: board)
    }

    static func restore(_ saved: Saved, ifUnchanged change: Int, board: NSPasteboard = .general) {
        guard let copies = saved.items, board.changeCount == change else { return }
        let items = copies.map { copy in
            let item = NSPasteboardItem()
            for (type, data) in copy { item.setData(data, forType: .init(type)) }
            return item
        }
        guard board.changeCount == change else { return }
        board.clearContents()
        if !items.isEmpty { board.writeObjects(items) }
    }
}

// App activation alone does not catch a move between windows of one process.
// Register only while an unattempted paste is waiting, never for other apps.
@MainActor
final class ReturnToField {
    let target: Destination
    private(set) var needsPolling = true
    private var observer: AXObserver?
    private let onChange: () -> Void

    init(_ target: Destination, onChange: @escaping () -> Void) {
        self.target = target
        self.onChange = onChange
        var created: AXObserver?
        let status = AXObserverCreate(target.pid, { _, _, _, context in
            guard let context else { return }
            MainActor.assumeIsolated {
                Unmanaged<ReturnToField>.fromOpaque(context).takeUnretainedValue().onChange()
            }
        }, &created)
        guard status == .success, let created else { return }
        let root = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(root, 0.15)
        let names = [kAXFocusedWindowChangedNotification, kAXFocusedUIElementChangedNotification]
        needsPolling = !names.allSatisfy { name in
            AXObserverAddNotification(created, root, name as CFString, Unmanaged.passUnretained(self).toOpaque()) == .success
        }
        guard !needsPolling else { return }
        observer = created
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
    }

    func stop() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
    }
}
