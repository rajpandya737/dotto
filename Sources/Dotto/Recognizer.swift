import FluidAudio
import Foundation

/// The same offline decoder and long-form policy as Presspeech Local.
actor Recognizer {
    enum Failure: Error { case wrongModel, unavailable }

    private var manager: AsrManager?
    private var inFlight = false

    func prepare() async throws {
        ModelHub.offlineMode = true
        let directory = AsrModels.defaultCacheDirectory(for: .v3)
        for (path, expected) in parakeetV3 {
            let url = directory.appendingPathComponent(path)
            guard try matchesModelHash(url, expected: expected) else { throw Failure.wrongModel }
        }
        let models = try await AsrModels.load(from: directory, version: .v3)
        manager = AsrManager(config: ASRConfig(melChunkContext: true), models: models)
        // Pay the first Core ML prediction cost before advertising readiness.
        // Each subsequent utterance gets a new decoder state.
        _ = try await transcribe([Float](repeating: 0, count: 16_000))
    }

    func transcribe(_ samples: [Float]) async throws -> String {
        guard let manager, !inFlight else { throw Failure.unavailable }
        inFlight = true
        defer { inFlight = false }
        var state = try TdtDecoderState()
        let result = try await manager.transcribe(samples, decoderState: &state, language: nil)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
