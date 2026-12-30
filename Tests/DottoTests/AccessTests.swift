import AppKit
import Testing
@testable import Dotto

struct AccessTests {
    @Test func pastePermissionUsesTheSystemSettingsTitle() {
        let cases = [
            (14, 0, "Accessibility"),
            (26, 6, "Accessibility"),
            (27, 0, "Device Control and Data Access"),
            (27, 2, "Device Control and Data Access"),
            (27, 3, "System & App Protection Override")
        ]
        for (major, minor, title) in cases {
            let version = OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0)
            #expect(Access.accessibility.paneTitle(on: version) == title)
            #expect(Access.mic.paneTitle(on: version) == "Microphone")
            #expect(Access.input.paneTitle(on: version) == "Input Monitoring")
        }
    }

    @Test func linksUsePrivacyAnchorsRegardlessOfTheMenuTitle() {
        let base = "x-apple.systempreferences:com.apple.preference.security?Privacy_"
        #expect(Access.accessibility.settingsURL?.absoluteString == base + "Accessibility")
        #expect(Access.input.settingsURL?.absoluteString == base + "ListenEvent")
        #expect(Access.mic.settingsURL?.absoluteString == base + "Microphone")
    }

    @MainActor @Test func repairGuideIdentifiesTheRunningCopyForBothAppLists() {
        _ = NSApplication.shared
        let app = URL(fileURLWithPath: "/Users/Test Person/Applications/Dotto.app")
        for permission in [Access.input, .accessibility] {
            let alert = PermissionGuide(permission: permission, appURL: app).alert()
            #expect(alert.messageText == permission.paneTitle())
            #expect(alert.informativeText.contains(app.path))
            #expect(alert.informativeText.contains("−"))
            #expect(alert.informativeText.contains("+"))
            #expect(alert.buttons.map(\.title) == ["Show App and Open Settings", "Cancel", "Reopen Dotto"])
        }
    }

    @MainActor @Test func microphoneGuideDoesNotSuggestAddingAMicEntryManually() {
        _ = NSApplication.shared
        let app = URL(fileURLWithPath: "/Applications/Dotto.app")
        let alert = PermissionGuide(permission: .mic, appURL: app).alert()
        #expect(alert.messageText == "Microphone")
        #expect(!alert.informativeText.contains(app.path))
        #expect(alert.buttons.first?.title == "Check Microphone Access")
        #expect(alert.buttons.last?.title == "Reopen Dotto")
    }
}
