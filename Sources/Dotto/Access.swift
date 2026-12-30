import AppKit
import ApplicationServices
import AVFoundation

// These are System Settings URL anchors. Their visible titles vary by macOS version.
enum Access: String {
    case mic = "Microphone"
    case input = "ListenEvent"
    case accessibility = "Accessibility"

    var settingsURL: URL? {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + rawValue)
    }

    func paneTitle(on version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> String {
        switch self {
        case .mic: return "Microphone"
        case .input: return "Input Monitoring"
        case .accessibility:
            // Dotto uses AX to check the focused field and paste, without an assistive technology entitlement.
            if (version.majorVersion, version.minorVersion) >= (27, 3) { return "System & App Protection Override" }
            if version.majorVersion == 27 { return "Device Control and Data Access" }
            return "Accessibility"
        }
    }

    static func missing(for key: TriggerKey) -> Access? {
        if AVCaptureDevice.authorizationStatus(for: .audio) != .authorized { return .mic }
        if !key.isFunctionKey && !CGPreflightListenEventAccess() { return .input }
        if !AXIsProcessTrusted() || !CGPreflightPostEventAccess() { return .accessibility }
        return nil
    }

    @MainActor func request() {
        switch self {
        case .mic:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { @Sendable _ in }
                return
            }
        case .input:
            _ = CGRequestListenEventAccess()
        case .accessibility:
            if !AXIsProcessTrusted() {
                _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            } else {
                _ = CGRequestPostEventAccess()
            }
        }
        if let settingsURL { NSWorkspace.shared.open(settingsURL) }
    }
}
