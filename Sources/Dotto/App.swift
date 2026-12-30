import AppKit

@main
enum Dotto {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = App()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let microphone = Microphone()
    private let recognizer = Recognizer()
    private let shortcut = Shortcut()
    private let bubble = RecordingBubble()
    private var session = Session()
    private var destination: Destination?
    private enum ModelState { case loading, downloading, ready, failed }
    private var modelState = ModelState.loading
    private var sleeping = false
    private var reopening = false
    private var watchdog: Task<Void, Never>?
    private var permissionCheck: Timer?
    private let shortcutMenu = ShortcutMenu()
    private let inputMenu = InputDeviceMenu()
    private let reminder = NSMenuItem(title: "Use a different shortcut from Presspeech", action: nil, keyEquivalent: "")

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let message = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let grant = NSMenuItem(title: "", action: #selector(allow), keyEquivalent: "")
    private let help = NSMenuItem(title: "Already enabled?", action: #selector(permissionHelp), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(message)
        grant.target = self
        grant.isHidden = true
        menu.addItem(grant)
        help.target = self
        help.isHidden = true
        menu.addItem(help)
        shortcutMenu.choose = { [weak self] key in self?.changeShortcut(to: key) }
        menu.addItem(shortcutMenu.item)
        inputMenu.choose = { [weak self] device in
            guard let self, session.phase == .idle, !shortcut.held else { return }
            inputMenu.select(device)
            updateReadiness()
        }
        menu.addItem(inputMenu.item)
        reminder.isHidden = true
        menu.addItem(reminder)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Dotto", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        shortcut.onEvent = { [weak self] action in self?.handle(action) }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(self, selector: #selector(suspend(_:)), name: name, object: nil)
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(resume(_:)), name: name, object: nil)
        }
        loadModel()
    }

    private func loadModel() {
        modelState = .loading
        updateReadiness()
        Task {
            do {
                do {
                    try await recognizer.prepare()
                } catch ModelStore.Failure.needsDownload {
                    let alert = NSAlert()
                    alert.messageText = "Download the speech model?"
                    alert.informativeText = "Dotto needs Parakeet TDT v3, a 461 MiB download from Hugging Face. After setup, dictation works offline."
                    alert.addButton(withTitle: "Download")
                    alert.addButton(withTitle: "Quit")
                    NSApp.activate()
                    guard alert.runModal() == .alertFirstButtonReturn else {
                        NSApp.terminate(nil)
                        return
                    }
                    modelState = .downloading
                    updateReadiness()
                    try await recognizer.prepare(allowDownload: true)
                }
                modelState = .ready
            } catch {
                modelState = .failed
                let alert = NSAlert()
                alert.messageText = "Couldn’t set up dictation"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
            updateReadiness()
        }
    }

    private func display(_ status: String? = nil, _ symbol: String = "dot.circle",
                         recording: Bool = false) {
        let text = status ?? "Hold \(shortcut.key.title) to dictate"
        message.title = text
        item.button?.toolTip = text
        item.button?.setAccessibilityLabel("Dotto. " + text)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: text)
        image?.isTemplate = true
        item.button?.image = image
        item.button?.contentTintColor = recording ? .systemRed : nil
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let available = session.phase == .idle && !shortcut.held
        // The normal permission timer can pause while a menu is tracking.
        if available, modelState == .ready, !help.isHidden { updateReadiness() }
        shortcutMenu.update(selected: shortcut.key, available: available)
        inputMenu.refresh(available: available)
        reminder.isHidden = !NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == "com.local.presspeech" || $0.bundleIdentifier == "com.rajpandya.presspeech"
        }
    }

    private func changeShortcut(to key: TriggerKey) {
        guard session.phase == .idle, !shortcut.held else { return }
        if Access.missing(for: key) != nil { disable() }
        if !shortcut.select(key) {
            let alert = NSAlert()
            alert.messageText = "Couldn’t use \(key.title)"
            alert.informativeText = "Another shortcut may already use that key. Dotto kept \(shortcut.key.title)."
            alert.runModal()
        }
        updateReadiness()
    }

    private func updateReadiness() {
        guard !sleeping, !reopening else { return }
        permissionCheck?.invalidate()
        permissionCheck = nil
        grant.isHidden = true
        grant.representedObject = nil
        help.isHidden = true
        if modelState == .failed {
            disable()
            display("Couldn’t load Parakeet v3", "exclamationmark.circle")
            grant.title = "Retry Model Setup"
            grant.isHidden = false
        } else if modelState == .downloading {
            display("Downloading Parakeet v3…", "arrow.down.circle")
        } else if modelState == .loading {
            display("Loading Parakeet…", "ellipsis.circle")
        } else if let missing = Access.missing(for: shortcut.key) {
            disable()
            let title = missing.paneTitle()
            display(missing == .accessibility ? "Allow Dotto to paste text" : "Dotto needs " + title,
                    "exclamationmark.circle")
            grant.title = (missing == .accessibility ? "Open " : "Enable ") + title + "…"
            grant.representedObject = missing
            grant.isHidden = false
            help.isHidden = false
            permissionCheck = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.updateReadiness() }
            }
        } else if shortcut.start() {
            if session.phase == .idle { display() }
        } else if shortcut.key.isFunctionKey {
            display("\(shortcut.key.title) unavailable. Choose another shortcut.", "exclamationmark.circle")
        } else {
            display("Reopen Dotto after granting Input Monitoring", "exclamationmark.circle")
            help.isHidden = false
        }
    }

    @objc private func allow() {
        if modelState == .failed { loadModel(); return }
        // A permission may have changed while the menu was open.
        guard let displayed = grant.representedObject as? Access,
              Access.missing(for: shortcut.key) == displayed else { updateReadiness(); return }
        displayed.request()
    }

    @objc private func permissionHelp() {
        guard session.phase == .idle, !sleeping, !reopening else { return }
        updateReadiness()
        guard !help.isHidden else { return }
        // If all checks passed but the modifier event tap failed, offer the input guide.
        let permission = grant.representedObject as? Access ?? .input
        permissionCheck?.invalidate()
        let guide = PermissionGuide(permission: permission, appURL: Bundle.main.bundleURL)
        NSApp.activate()
        let response = guide.alert().runModal()
        updateReadiness()
        guard !help.isHidden, !sleeping, !reopening,
              (grant.representedObject as? Access ?? .input) == permission else { return }
        switch response {
        case .alertFirstButtonReturn: guide.openSettings()
        case .alertThirdButtonReturn: reopen()
        default: break
        }
    }

    private func reopen() {
        reopening = true
        disable()
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.activates = false
        Task {
            let next = try? await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config)
            if let next, next.processIdentifier != ProcessInfo.processInfo.processIdentifier, !next.isTerminated {
                NSApp.terminate(nil)
            } else {
                reopening = false
                updateReadiness()
                display("Couldn’t reopen Dotto. Quit and open it from Finder.", "exclamationmark.circle")
            }
        }
    }

    @objc private func suspend(_ notification: Notification) {
        sleeping = true
        disable()
    }

    @objc private func resume(_ notification: Notification) {
        sleeping = false
        updateReadiness()
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        suspend(notification)
    }

    private func disable() {
        shortcut.stop()
        cancel()
    }

    private func cancel() {
        watchdog?.cancel()
        watchdog = nil
        if session.finish(session.id) { microphone.cancel(session.id) }
        bubble.hide()
        destination = nil
    }

    private func handle(_ event: Shortcut.Event) {
        guard shortcut.isActive else { return }
        switch event {
        case .down:
            guard Access.missing(for: shortcut.key) == nil else { updateReadiness(); return }
            guard let id = session.press() else { return }
            display("Opening microphone…", "circle.dotted")
            microphone.start(id, device: inputMenu.selected, ready: { [weak self] samples in
                guard let self, session.id == id, session.phase == .holding else { return }
                bubble.listen(to: samples)
                display("Listening", "record.circle.fill", recording: true)
            }, failed: { [weak self] in
                guard let self, session.id == id, session.phase == .holding || session.phase == .draining else { return }
                cancel()
                display("Microphone unavailable. Reconnect it or change Input Device.", "exclamationmark.circle")
            })
            // The microphone starts on its own queue while we identify the destination.
            destination = Destination.current()
            watchdog = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(120)) } catch { return }
                guard let self, session.id == id, session.phase == .holding else { return }
                cancel()
                display("Recording stopped after two minutes", "exclamationmark.circle")
            }
        case .up:
            guard let id = session.release() else { return }
            bubble.release()
            watchdog?.cancel()
            watchdog = nil
            display("Transcribing…", "ellipsis.circle")
            Task { await finish(id) }
        case .interrupted:
            cancel()
            display("Shortcut interrupted. Try again.", "exclamationmark.circle")
        }
    }

    private func finish(_ id: UInt64) async {
        do {
            let samples = try await microphone.finish(id)
            guard session.beginDecoding(id) else { return }
            let text = try await recognizer.transcribe(samples)
            guard session.finish(id) else { return }
            bubble.hide()
            defer { destination = nil }
            guard !text.isEmpty else { display("No speech detected. Try again.", "exclamationmark.circle"); return }
            switch Destination.deliver(text, to: destination) {
            case .sent: display()
            case .copied: display("Text copied. Press ⌘V to paste.", "doc.on.doc")
            case .unavailable: display("Couldn’t copy text", "exclamationmark.circle")
            }
        } catch {
            guard session.finish(id) else { return }
            bubble.hide()
            destination = nil
            display(error is MicError ? "No usable audio. Try again." : "Transcription failed. Try again.",
                    "exclamationmark.circle")
        }
    }
}
