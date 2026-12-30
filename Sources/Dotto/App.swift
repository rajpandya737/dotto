import AppKit
import AVFoundation
import OSLog

@main @MainActor
final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var item: NSStatusItem!
    private let keyboard = Keyboard()
    private lazy var dictation = Dictation()
    private var shortcut = Shortcut(rawValue: UserDefaults.standard.integer(forKey: "dictationKeyCode")) ?? .rightOption
    private var input = UserDefaults.standard.dictionary(forKey: "inputDevice")?["uid"] as? String
    private var inputs = [Microphone]()
    private var inputLoad: Task<Void, Never>?
    private var access = Access.microphone
    private var notice: String?
    private enum Model { case loading, downloading, ready, failed }
    private var model = Model.loading
    private var menuOpen = false
    private var sleeping = false

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = App()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--check-permissions") {
            let mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            let ax = AXIsProcessTrusted()
            let post = ax && CGPreflightPostEventAccess()
            let tap = ax && keyboard.start()
            print("microphone=\(mic) accessibility=\(ax) post=\(post) tap=\(tap)")
            keyboard.stop()
            NSApp.terminate(nil)
            return
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        keyboard.select(shortcut)
        keyboard.onSignal = { [weak self] signal in
            // Leave the tap immediately. AppKit and AVFoundation calls run outside it.
            DispatchQueue.main.async { self?.handle(signal) }
        }
        dictation.notify = { [weak self] message in
            self?.notice = message
            self?.updateIcon()
        }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.screensDidSleepNotification] {
            center.addObserver(self, selector: #selector(sleep), name: name, object: nil)
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.screensDidWakeNotification] {
            center.addObserver(self, selector: #selector(wake), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(focus), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(devicesChanged), name: name, object: nil)
        }
        refreshInputs()
        refreshAccess()
        prepare()
        if !UserDefaults.standard.bool(forKey: "didRequestAccess") {
            UserDefaults.standard.set(true, forKey: "didRequestAccess")
            Task {
                if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                    _ = await AVCaptureDevice.requestAccess(for: .audio)
                }
                refreshAccess()
                if access == .control {
                    _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                }
            }
        }
    }

    @objc private func prepare() {
        model = .loading
        updateIcon()
        Task {
            do {
                try await dictation.speech.prepare { [weak self] in
                    Task { @MainActor in
                        if self?.model == .loading {
                            self?.model = .downloading
                            self?.updateIcon()
                        }
                    }
                }
                model = .ready
                log.notice("Model ready")
            } catch {
                model = .failed
                log.error("Could not install or load the pinned speech model")
            }
            updateIcon()
        }
    }

    private func refreshAccess() {
        let mic = AVCaptureDevice.authorizationStatus(for: .audio)
        let trusted = AXIsProcessTrusted()
        let canPost = trusted && CGPreflightPostEventAccess()
        if mic == .authorized && canPost && !sleeping {
            keyboard.start()
        } else {
            keyboard.stop()
            dictation.cancel()
        }
        let verified = Access.status(mic: mic, trusted: trusted, canPost: canPost, listening: keyboard.active)
        if access != verified {
            log.notice("Permissions mic=\(mic == .authorized) AX=\(trusted) post=\(canPost) tap=\(self.keyboard.active)")
        }
        access = verified
        EchoCancellation.shared.configure(enabled: access == .ready && !sleeping, selected: input)
        updateIcon()
    }

    private func handle(_ signal: KeyState.Signal) {
        switch signal {
        case .press:
            guard !menuOpen, !sleeping, model == .ready, access == .ready else { return }
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, AXIsProcessTrusted()
            else { return refreshAccess() }
            dictation.press(uid: input)
        case .release: dictation.release()
        case .cancel:
            if dictation.phase == .recording { dictation.cancel() }
        }
    }

    @objc private func sleep() {
        sleeping = true
        keyboard.stop()
        EchoCancellation.shared.configure(enabled: false, selected: nil)
        dictation.cancel()
        dictation.clearPending()
    }

    @objc private func wake() {
        sleeping = false
        refreshInputs()
        refreshAccess()
    }

    @objc private func focus(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        dictation.changedFocus(to: app?.processIdentifier)
        if access != .ready && !sleeping { refreshAccess() }
    }

    @objc nonisolated private func devicesChanged() {
        Task { @MainActor in self.refreshInputs() }
    }

    private func refreshInputs() {
        inputLoad?.cancel()
        inputLoad = Task {
            let devices = await Task.detached(priority: .utility) { Microphone.inputs() }.value
            guard !Task.isCancelled else { return }
            inputs = devices
            updateIcon()
        }
    }

    private var disconnected: Bool { input != nil && !inputs.contains { $0.uid == input } }

    private func updateIcon() {
        let symbol = access.statusSymbol(preparing: model == .loading || model == .downloading)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Dotto")
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = notice ?? (access == .ready ? "Dotto" : access.title)
    }

    func menuWillOpen(_ menu: NSMenu) { menuOpen = true }
    func menuDidClose(_ menu: NSMenu) { menuOpen = false }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshAccess()
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector? = nil, to parent: NSMenu? = nil) -> NSMenuItem {
            let row = NSMenuItem(title: title, action: action, keyEquivalent: "")
            row.target = self
            row.isEnabled = action != nil
            (parent ?? menu).addItem(row)
            return row
        }
        switch model {
        case .loading: _ = add("Preparing Parakeet…")
        case .downloading: _ = add("Downloading Parakeet · 483 MB…")
        case .failed: _ = add("Retry Model Setup…", #selector(prepare))
        case .ready: _ = add("Hold \(shortcut.name) to dictate")
        }
        if access != .ready {
            _ = add(access.title, #selector(requestAccess))
            _ = add("Permission Help…", #selector(help))
        }
        if let notice { _ = add(notice) }
        if disconnected { _ = add("Selected microphone disconnected") }
        if dictation.pending != nil { _ = add("Copy Dictation", #selector(copyText)) }
        menu.addItem(.separator())
        let keys = NSMenu()
        keys.autoenablesItems = false
        let shortcutRow = add("Shortcut")
        shortcutRow.submenu = keys
        shortcutRow.isEnabled = true
        for option in Shortcut.allCases {
            if option == .f1 { keys.addItem(.separator()) }
            let row = add(option.name, #selector(selectKey), to: keys)
            row.tag = option.rawValue
            row.state = option == shortcut ? .on : .off
        }
        let devices = NSMenu()
        let deviceRow = add("Input Device")
        deviceRow.submenu = devices
        deviceRow.isEnabled = true
        let system = add("System Default", #selector(selectInput), to: devices)
        system.state = input == nil ? .on : .off
        for mic in inputs {
            let row = add(mic.name, #selector(selectInput), to: devices)
            row.representedObject = mic.uid
            row.state = input == mic.uid ? .on : .off
        }
        menu.addItem(.separator())
        add("Quit Dotto", #selector(quit)).keyEquivalent = "q"
    }

    @objc private func requestAccess() {
        if access == .shortcut {
            refreshAccess()
            if access == .shortcut { notice = "Shortcut unavailable. Choose another key." }
            return
        }
        access.request { [weak self] in self?.refreshAccess() }
    }
    @objc private func help() { access.help() }

    @objc private func selectKey(_ sender: NSMenuItem) {
        guard let key = Shortcut(rawValue: sender.tag) else { return }
        shortcut = key
        keyboard.select(key)
        notice = nil
        refreshAccess()
        UserDefaults.standard.set(key.rawValue, forKey: "dictationKeyCode")
    }

    @objc private func selectInput(_ sender: NSMenuItem) {
        input = sender.representedObject as? String
        EchoCancellation.shared.configure(enabled: access == .ready && !sleeping, selected: input)
        if let input {
            UserDefaults.standard.set(["uid": input, "name": sender.title], forKey: "inputDevice")
        } else {
            UserDefaults.standard.removeObject(forKey: "inputDevice")
        }
        notice = nil
        updateIcon()
    }

    @objc private func copyText() {
        guard let text = dictation.pending else { return }
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(text, forType: .string) {
            dictation.clearPending()
            notice = nil
            updateIcon()
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }
    func applicationWillTerminate(_ notification: Notification) {
        keyboard.stop()
        dictation.cancel()
    }
}
