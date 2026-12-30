import AppKit
import OSLog

// Only this object can advance a hold. Identity, not just phase, guards async returns.
@MainActor
final class Dictation {
    enum Phase: Equatable { case idle, recording, transcribing, pasting }

    @MainActor private final class Hold {
        let start = ContinuousClock.now
        let capture: any Recording
        let inputCount: UInt32
        let pid: pid_t
        let destination: Task<Destination?, Never>
        var work: Task<Void, Never>?
        var phase: Phase = .recording
        var focusChanged = false

        init(pid: pid_t, inputCount: UInt32, capture: any Recording, delivery: any TextDelivery) {
            self.inputCount = inputCount
            self.capture = capture
            self.pid = pid
            destination = Task { await delivery.destination(pid: pid) }
        }
    }

    let speech = Speech()
    private let delivery: any TextDelivery
    private let bubble: Bubble?
    private let recorder: () -> any Recording
    private let inputCount: () -> UInt32
    private let frontmostPID: () -> pid_t

    init(delivery: any TextDelivery = Delivery(), bubble: Bubble? = Bubble(),
         frontmostPID: @escaping () -> pid_t = { NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1 },
         inputCount: @escaping () -> UInt32 = {
             // Include keyboard window switches even for a function-key shortcut.
             CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown)
                 &+ CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown)
         }, recorder: @escaping () -> any Recording = { Capture() }) {
        self.frontmostPID = frontmostPID
        self.inputCount = inputCount
        self.delivery = delivery
        self.bubble = bubble
        self.recorder = recorder
    }
    private var current: Hold?
    var phase: Phase { current?.phase ?? .idle }
    var notify: (String?) -> Void = { _ in }
    private(set) var pending: String?
    private var expiry: Task<Void, Never>?
    private var waiting: ReturnToField?
    private var resume: Task<Void, Never>?

    func press(uid: String?) {
        guard current == nil else { return }
        clearPending()
        let hold = Hold(pid: frontmostPID(), inputCount: inputCount(), capture: recorder(), delivery: delivery)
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
        // Only changes before key-up invalidate the intent. A switch during
        // the microphone tail or recognition must not erase the original field.
        let keepTarget = !hold.focusChanged && inputCount() == hold.inputCount && frontmostPID() == hold.pid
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
                let target = keepTarget ? destination : nil
                let result = await delivery.insert(text, at: target, onReturn: false)
                guard current === hold else { return }
                log.info("Release to delivery \(Int((CACurrentMediaTime() - released) * 1000)) ms")
                switch result {
                case .changed:
                    log.notice("Observed expected caret movement in original field")
                    end(hold)
                case .awaitingFocus, .manual, .unconfirmed:
                    log.notice("Copy available. Edit unconfirmed=\(result == .unconfirmed)")
                    let retry = result == .awaitingFocus ? target : nil
                    remember(text, target: retry)
                    end(hold, message: Self.message(for: result))
                }
            } catch let issue as CaptureFailure {
                end(hold, message: issue.message)
            } catch {
                end(hold, message: "Could not transcribe. Try again.")
            }
        }
    }

    func changedFocus(to pid: pid_t?) {
        if let pid, waiting?.target.pid == pid { checkReturn() }
        guard let current, current.work == nil, pid != current.pid else { return }
        current.focusChanged = true
    }

    private static func message(for result: DeliveryResult) -> String? {
        switch result {
        case .changed: nil
        case .awaitingFocus: "Return to the original field within a minute to paste."
        case .manual: "Couldn’t paste here. Choose Copy Dictation."
        case .unconfirmed: "Check the field. If text is missing, choose Copy Dictation."
        }
    }

    private func remember(_ text: String, target: Destination?) {
        clearPending()
        pending = text
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            self?.clearPending()
            self?.notify(nil)
        }
        guard let target, target.canResume else { return }
        waiting = ReturnToField(target) { [weak self] in self?.checkReturn() }
        // Cover a return between the failed focus check and registration.
        checkReturn()
    }

    private func checkReturn() {
        guard let waiting, let text = pending, resume == nil else { return }
        resume = Task { [weak self] in
            guard let self else { return }
            defer { if self.waiting === waiting { self.resume = nil } }
            // Window activation can precede the field regaining focus. Let
            // the app settle and let the user release Command after Cmd-Tab.
            var delay = 90
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard self.waiting === waiting, !Task.isCancelled else { return }
                delay = min(delay * 2, 500)
                guard let field = await delivery.destination(pid: waiting.target.pid),
                      waiting.target.sameField(as: field) else {
                    // Apps without focus notifications need a bounded fallback.
                    if delay == 500 && !waiting.needsPolling { return }
                    continue
                }
                guard self.waiting === waiting, !Task.isCancelled else { return }
                // Never retry a posted key or an acknowledged AX edit.
                let result = waiting.target.matches(field)
                    ? await delivery.insert(text, at: waiting.target, onReturn: true) : .manual
                guard self.waiting === waiting, !Task.isCancelled else { return }
                if result == .awaitingFocus { continue }
                stopWaiting()
                if result == .changed { clearPending() }
                notify(Self.message(for: result))
                return
            }
        }
    }

    private func stopWaiting() {
        waiting?.stop()
        waiting = nil
        resume?.cancel()
        resume = nil
    }

    func requireManualCopy() {
        guard waiting != nil else { return }
        stopWaiting()
        notify(Self.message(for: .manual))
    }

    func copyPending(to board: NSPasteboard = .general) {
        guard let pending else { return }
        stopWaiting()
        board.clearContents()
        if board.setString(pending, forType: .string) {
            clearPending()
            notify(nil)
        } else {
            notify("Couldn’t copy. Try Copy Dictation again.")
        }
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
        stopWaiting()
        expiry?.cancel()
        expiry = nil
        pending = nil
    }
}
