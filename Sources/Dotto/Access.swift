import AppKit
import AVFoundation

enum Access: Equatable {
    case microphone, control, shortcut, ready

    static func status(mic: AVAuthorizationStatus, trusted: Bool, canPost: Bool, listening: Bool) -> Self {
        if mic != .authorized { return .microphone }
        if !trusted || !canPost { return .control }
        return listening ? .ready : .shortcut
    }

    static func controlName(_ version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> String {
        if version.majorVersion < 27 { return "Accessibility" }
        if version.majorVersion == 27 && version.minorVersion < 3 { return "Device Control and Data Access" }
        return "System & App Protection Override"
    }

    func statusSymbol(preparing: Bool) -> String {
        switch self {
        case .microphone, .control: "exclamationmark.circle"
        case .ready, .shortcut: preparing ? "ellipsis.circle" : "waveform"
        }
    }

    var title: String {
        switch self {
        case .microphone: "Allow Microphone…"
        case .control: "Allow \(Self.controlName())…"
        case .shortcut: "Reconnect Dictation Shortcut…"
        case .ready: ""
        }
    }

    @MainActor
    func request(completion: @escaping @MainActor () -> Void) {
        let isMic = self == .microphone
        if isMic && AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            Task {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                completion()
            }
            return
        }
        if !isMic {
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        let section = isMic ? "Privacy_Microphone" : "Privacy_Accessibility"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(section)") {
            NSWorkspace.shared.open(url)
        }
        completion()
    }

    @MainActor
    func help() {
        let pane = self == .microphone ? "Microphone" : Self.controlName()
        let alert = NSAlert()
        alert.messageText = "Check \(pane)"
        alert.informativeText = """
        In System Settings, open Privacy & Security, then \(pane). Enable Dotto for the apps where you dictate. Quit Dotto and reopen the installed copy.

        If the switch is already on, turn it off and back on. If this started after a change of signer, remove only the old Dotto entry if the pane allows it, then add the installed copy again. Check that there is only one installed copy.
        """
        alert.runModal()
    }
}
