import AppKit
import OSLog

// Only this object can advance a hold. Identity, not just phase, guards async returns.
@MainActor
final class Dictation {
    enum Phase: Equatable { case idle, recording, transcribing, pasting }

    @MainActor private final class Hold {
        let start = ContinuousClock.now
        let capture: any Recording
        let clicks: UInt32
        let pid: pid_t
        let destination: Task<Destination?, Never>
        var work: Task<Void, Never>?
        var phase: Phase = .recording
        var focusChanged = false

        init(pid: pid_t, clicks: UInt32, capture: any Recording, delivery: any TextDelivery) {
            self.clicks = clicks
            self.capture = capture
            self.pid = pid
            destination = Task { await delivery.destination(pid: pid) }
        }
    }

    let speech = Speech()
    private let delivery: any TextDelivery
    private let bubble: Bubble?
    private let recorder: () -> any Recording
    private let clickCount: () -> UInt32

    init(delivery: any TextDelivery = Delivery(), bubble: Bubble? = Bubble(),
         clickCount: @escaping () -> UInt32 = {
             CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown)
         }, recorder: @escaping () -> any Recording = { Capture() }) {
        self.clickCount = clickCount
        self.delivery = delivery
        self.bubble = bubble
        self.recorder = recorder
    }
    private var current: Hold?
    var phase: Phase { current?.phase ?? .idle }
    var notify: (String?) -> Void = { _ in }
    private(set) var pending: String?
    private var expiry: Task<Void, Never>?

    func press(uid: String?) {
        guard current == nil else { return }
        clearPending()
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1
        let hold = Hold(pid: pid, clicks: clickCount(), capture: recorder(), delivery: delivery)
        current = hold
        hold.capture.start(uid: uid) { [weak self, weak hold] issue in
            Task { @MainActor in
                guard let self, let hold, self.current === hold else { return }
                self.cancel(issue.message)
            }
        }
        bubble?.show(hold.capture.meter)
        notify(nil)
    }

    func release() {
        guard let hold = current, hold.phase == .recording, hold.work == nil else { return }
        guard hold.start.duration(to: .now) >= .milliseconds(140) else { return cancel() }
        let released = CACurrentMediaTime()
        hold.work = Task { [weak self, weak hold] in
            guard let self, let hold else { return }
            do {
                // Leave the last audio packet time to arrive, including Bluetooth latency.
                try await Task.sleep(for: .milliseconds(115))
                let samples = try await hold.capture.finish()
                guard current === hold else { return }
                hold.phase = .transcribing
                bubble?.processing()
                let start = CACurrentMediaTime()
                let text = try await speech.recognize(samples)
                guard current === hold else { return }
                log.notice("Recognition took \(Int((CACurrentMediaTime() - start) * 1000)) ms")
                guard !text.isEmpty else { return end(hold, message: "No speech detected. Try again.") }
                let destination = await hold.destination.value
                guard current === hold else { return }
                hold.phase = .pasting
                let clicked = clickCount() != hold.clicks
                let result = await delivery.insert(text, at: hold.focusChanged || clicked ? nil : destination)
                guard current === hold else { return }
                log.info("Release to delivery \(Int((CACurrentMediaTime() - released) * 1000)) ms")
                switch result {
                case .changed:
                    log.notice("Observed expected caret movement in original field")
                    end(hold)
                case .manual, .unconfirmed:
                    // CGEvent posting has no receipt. Keep one short-lived manual
                    // recovery action and never retry the paste automatically.
                    log.notice("Copy available. Edit unconfirmed=\(result == .unconfirmed)")
                    pending = text
                    expiry = Task { [weak self] in
                        do { try await Task.sleep(for: .seconds(60)) } catch { return }
                        self?.clearPending()
                        self?.notify(nil)
                    }
                    end(hold, message: result == .manual
                        ? "Couldn’t paste here. Choose Copy Dictation."
                        : "Check the field. If text is missing, choose Copy Dictation.")
                }
            } catch let issue as CaptureFailure {
                end(hold, message: issue.message)
            } catch {
                end(hold, message: "Could not transcribe. Try again.")
            }
        }
    }

    func changedFocus(to pid: pid_t?) {
        guard let current, pid != current.pid else { return }
        current.focusChanged = true
        if current.phase == .pasting { current.work?.cancel() }
    }

    func cancel(_ message: String? = nil) {
        guard let hold = current else { return }
        hold.work?.cancel()
        hold.capture.cancel()
        end(hold, message: message)
    }

    private func end(_ hold: Hold, message: String? = nil) {
        guard current === hold else { return }
        current = nil
        hold.destination.cancel()
        hold.work = nil
        bubble?.hide()
        notify(message)
    }

    func clearPending() {
        expiry?.cancel()
        expiry = nil
        pending = nil
    }
}
