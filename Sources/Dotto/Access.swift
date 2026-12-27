import AppKit
import ApplicationServices
import AVFoundation

enum Access: String {
    case mic = "Microphone"
    case input = "Input Monitoring"
    case accessibility = "Accessibility"

    static func missing(for key: TriggerKey) -> Access? {
        if AVCaptureDevice.authorizationStatus(for: .audio) != .authorized { return .mic }
        if !key.isFunctionKey && !CGPreflightListenEventAccess() { return .input }
        if !AXIsProcessTrusted() || !CGPreflightPostEventAccess() { return .accessibility }
        return nil
    }

    @MainActor func request() {
        let pane: String
        switch self {
        case .mic:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { @Sendable _ in }
                return
            }
            pane = "Microphone"
        case .input:
            _ = CGRequestListenEventAccess()
            pane = "ListenEvent"
        case .accessibility:
            if !AXIsProcessTrusted() {
                _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            } else {
                _ = CGRequestPostEventAccess()
            }
            pane = "Accessibility"
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane) {
            NSWorkspace.shared.open(url)
        }
    }
}
