import Foundation

/// One utterance owns its microphone callbacks, decoder result and paste target.
/// A late completion following sleep or cancellation can't finish a new hold.
struct Session {
    enum Phase: Equatable { case idle, holding, draining, decoding }
    private(set) var phase: Phase = .idle
    private(set) var id: UInt64 = 0

    mutating func press() -> UInt64? {
        guard phase == .idle else { return nil }
        id &+= 1
        phase = .holding
        return id
    }

    mutating func release() -> UInt64? {
        guard phase == .holding else { return nil }
        phase = .draining
        return id
    }

    mutating func beginDecoding(_ token: UInt64) -> Bool {
        guard token == id, phase == .draining else { return false }
        phase = .decoding
        return true
    }

    @discardableResult mutating func finish(_ token: UInt64) -> Bool {
        guard token == id, phase != .idle else { return false }
        phase = .idle
        return true
    }
}

struct EndOfSpeech {
    // A callback that started before key-up can finish after it. Wait for
    // actual post-release samples before treating the end of a word as quiet.
    static func finished(elapsed: Double, hasNewAudio: Bool, rms: Float, peak: Float) -> Bool {
        if elapsed >= 0.4 { return true }
        let threshold = min(0.012, max(0.003, peak * 0.06))
        return elapsed >= 0.08 && hasNewAudio && rms < threshold
    }
}
