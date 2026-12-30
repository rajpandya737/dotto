import Foundation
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
}
