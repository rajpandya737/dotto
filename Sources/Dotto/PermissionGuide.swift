import AppKit

/// A failed preflight can't tell us whether the user denied access or an old
/// build is still listed. Leave the choice and the approval in System Settings.
@MainActor
struct PermissionGuide {
    let permission: Access
    let appURL: URL

    func alert() -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = permission.paneTitle()
        if permission == .mic {
            alert.informativeText = """
                Dotto can’t use your microphone. Allow access when prompted or turn on Dotto in Privacy & Security → Microphone.

                If it’s already on, turn it off and back on for Dotto, then reopen the app.
                """
            alert.addButton(withTitle: "Check Microphone Access")
        } else {
            let purpose = permission == .input ? "detect your shortcut" : "paste into the active text field"
            alert.informativeText = """
                Dotto needs this permission to \(purpose). After an update, the switch can still refer to an older copy.

                1. If Dotto is listed, select its row and click −.
                2. Click +. Press ⇧⌘G and enter the path below, or drag the app from Finder into the file picker.
                3. Click Open and turn on Dotto. Choose Quit & Reopen if prompted.

                \(appURL.path)
                """
            alert.addButton(withTitle: "Show App and Open Settings")
        }
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "Reopen Dotto")
        return alert
    }

    func openSettings() {
        if permission == .mic {
            permission.request()
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([appURL])
        if let url = permission.settingsURL { NSWorkspace.shared.open(url) }
    }
}
