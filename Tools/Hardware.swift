import AppKit
import AVFoundation
import OSLog

let log = Logger(subsystem: "com.rajpandya.dotto.preview", category: "hardware")

@main @MainActor
struct Hardware {
    static let keyboard = Keyboard()
    static var pressed = false
    static var released = false

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { await run() }
        app.run()
    }

    static func report(_ line: String) {
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }

    static func run() async {
        let preflight = CommandLine.arguments.contains("--preflight")
        let echo = CommandLine.arguments.contains("--echo")
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        report("access mic=\(status.rawValue) ax=\(AXIsProcessTrusted())")
        if preflight {
            if AXIsProcessTrusted() { report("tap=\(keyboard.start())") }
            NSApp.terminate(nil)
            return
        }
        if await AVCaptureDevice.requestAccess(for: .audio) {
            let inputs = await Task.detached { Microphone.inputs() }.value
            let before = Microphone.defaultUID()
            if echo {
                guard EchoRoute.current(selected: nil) != nil else {
                    report("Select built-in speakers and microphone in Sound settings.")
                    NSApp.terminate(nil)
                    return
                }
                EchoCancellation.shared.configure(enabled: true, selected: before)
                try? await Task.sleep(for: .seconds(3))
            }
            report("inputs=\(inputs.count) defaultMatches=\(inputs.contains { $0.uid == before })")
            for input in inputs where input.uid == "BuiltInMicrophoneDevice" || input.bluetooth ||
                input.name.contains("MacBook") || input.name.contains("AirPods") || input.name.contains("USB") {
                if echo && input.uid != before { continue }
                for run in 1...3 {
                    let capture = Capture()
                    capture.start(uid: input.uid) { _ in }
                    try? await Task.sleep(for: .milliseconds(run == 1 ? 1900 : 950))
                    let label = input.bluetooth ? "bluetooth" : (input.name.contains("USB") ? "usb" : "internal")
                    do {
                        let count = try await capture.finish().count
                        let ms = Int(await capture.startupTime() ?? -1)
                        report("\(label) run=\(run) firstMs=\(ms) frames=\(count)")
                    } catch { report("\(label) failed=\(error)") }
                    if !echo { try? await Task.sleep(for: .milliseconds(350)) }
                }
            }
            report("defaultUnchanged=\(before == Microphone.defaultUID())")
        } else { report("Microphone unavailable") }

        if echo {
            NSApp.terminate(nil)
            return
        }
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            report("waiting for accessibility")
            for _ in 0..<180 {
                try? await Task.sleep(for: .seconds(1))
                if AXIsProcessTrusted() { break }
            }
        }
        if AXIsProcessTrusted() {
            keyboard.select(.rightControl)
            keyboard.onSignal = { signal in
                if signal == .press { pressed = true }
                if signal == .release && pressed { released = true }
            }
            report("tap=\(keyboard.start())")
            if keyboard.active {
                for _ in 0..<120 {
                    try? await Task.sleep(for: .seconds(1))
                    if released { break }
                }
                report("shortcut=\(released)")
            }
            keyboard.stop()
        }
        report("done")
        NSApp.terminate(nil)
    }
}
