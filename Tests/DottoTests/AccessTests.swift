import AVFoundation
import Testing
@testable import Dotto

@Test func actualGrantsAndTapAreRequired() {
    for state in [AVAuthorizationStatus.denied, .notDetermined, .restricted] {
        #expect(Access.status(mic: state, trusted: true, canPost: true, listening: true) == .microphone)
    }
    #expect(Access.status(mic: .authorized, trusted: false, canPost: true, listening: true) == .control)
    #expect(Access.status(mic: .authorized, trusted: true, canPost: false, listening: true) == .control)
    #expect(Access.status(mic: .authorized, trusted: true, canPost: true, listening: false) == .shortcut)
    #expect(Access.status(mic: .authorized, trusted: true, canPost: true, listening: true) == .ready)
}

@Test func privacyPaneNames() {
    #expect(Access.controlName(.init(majorVersion: 14, minorVersion: 6, patchVersion: 0)) == "Accessibility")
    #expect(Access.controlName(.init(majorVersion: 27, minorVersion: 0, patchVersion: 0)) == "Device Control and Data Access")
    #expect(Access.controlName(.init(majorVersion: 27, minorVersion: 3, patchVersion: 0)) == "System & App Protection Override")
}

@Test func onlyMissingPermissionsShowTheWarningIcon() {
    for preparing in [false, true] {
        #expect(Access.microphone.statusSymbol(preparing: preparing) == "exclamationmark.circle")
        #expect(Access.control.statusSymbol(preparing: preparing) == "exclamationmark.circle")
        let normal = preparing ? "ellipsis.circle" : "waveform"
        #expect(Access.ready.statusSymbol(preparing: preparing) == normal)
        #expect(Access.shortcut.statusSymbol(preparing: preparing) == normal)
    }
}
