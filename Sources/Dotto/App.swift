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
final class App: NSObject, NSApplicationDelegate {
    private let microphone = Microphone()
    private let recognizer = Recognizer()
    private let shortcut = Shortcut()
    private let bubble = RecordingBubble()
    private var session = Session()
    private var destination: Destination?
    private var modelReady = false
    private var modelFailed = false
    private var sleeping = false
    private var enabled = false
    private var watchdog: Task<Void, Never>?
    private var permissionCheck: Timer?
    private var conflictShown = false

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let message = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let grant = NSMenuItem(title: "", action: #selector(allow), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.addItem(message)
        grant.target = self
        grant.isHidden = true
        menu.addItem(grant)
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
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(self, selector: #selector(appChanged(_:)), name: name, object: nil)
        }
        updateReadiness()
        Task {
            do {
                try await recognizer.prepare()
                modelReady = true
            } catch {
                modelFailed = true
            }
            updateReadiness()
        }
    }

    private func display(_ text: String = "Hold Right Option to dictate", _ symbol: String = "dot.circle",
                         recording: Bool = false) {
        message.title = text
        item.button?.toolTip = text
        item.button?.setAccessibilityLabel("Dotto. " + text)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: text)
        image?.isTemplate = true
        item.button?.image = image
        item.button?.contentTintColor = recording ? .systemRed : nil
    }

    private static let conflicts = ["com.local.presspeech", "com.rajpandya.presspeech"]

    private func updateReadiness() {
        guard !sleeping else { return }
        permissionCheck?.invalidate()
        permissionCheck = nil
        grant.isHidden = true
        if NSWorkspace.shared.runningApplications.contains(where: {
            Self.conflicts.contains($0.bundleIdentifier ?? "")
        }) {
            disable()
            display("Quit Presspeech to use Right Option", "pause.circle")
            if !conflictShown {
                conflictShown = true
                let alert = NSAlert()
                alert.messageText = "Right Option is in use"
                alert.informativeText = "Quit Presspeech to start Dotto. Dotto will wait here in the menu bar."
                alert.addButton(withTitle: "OK")
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            }
        } else if modelFailed {
            disable()
            display("Couldn’t load Parakeet v3. Check the local model and reopen Dotto.", "exclamationmark.circle")
        } else if let missing = Access.missing {
            disable()
            display("Dotto needs " + missing.rawValue, "exclamationmark.circle")
            grant.title = "Enable " + missing.rawValue + "…"
            grant.isHidden = false
            permissionCheck = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.updateReadiness() }
            }
        } else if !modelReady {
            display("Loading Parakeet…", "ellipsis.circle")
        } else if !enabled {
            enabled = shortcut.start()
            if enabled { display() }
            else { display("Reopen Dotto after granting Input Monitoring", "exclamationmark.circle") }
        }
    }

    @objc private func allow() { Access.missing?.request() }

    @objc private func appChanged(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              Self.conflicts.contains(app.bundleIdentifier ?? "") else { return }
        DispatchQueue.main.async { [weak self] in self?.updateReadiness() }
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
        if enabled { shortcut.stop() }
        enabled = false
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
        guard enabled else { return }
        switch event {
        case .down:
            guard Access.missing == nil else { updateReadiness(); return }
            guard let id = session.press() else { return }
            display("Opening microphone…", "circle.dotted")
            microphone.start(id, ready: { [weak self] samples in
                guard let self, session.id == id, session.phase == .holding else { return }
                bubble.listen(to: samples)
                display("Listening", "record.circle.fill", recording: true)
            }, failed: { [weak self] in
                guard let self, session.id == id, session.phase == .holding || session.phase == .draining else { return }
                cancel()
                display("Microphone unavailable. Hold Right Option to retry.", "exclamationmark.circle")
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
