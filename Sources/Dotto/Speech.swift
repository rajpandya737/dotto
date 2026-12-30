import CryptoKit
import FluidAudio
import Foundation
import OSLog

let log = Logger(subsystem: "com.rajpandya.dotto", category: "dictation")

struct ModelStore: Sendable {
    let directory: URL
    let seed: URL?
    static let standard = ModelStore(
        directory: URL.applicationSupportDirectory.appending(path: "Dotto/Models/\(ModelPin.revision)"),
        seed: URL.applicationSupportDirectory.appending(path: "FluidAudio/Models/parakeet-tdt-0.6b-v3")
    )

    static func matches(_ url: URL, _ expected: String) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        var sha = SHA256()
        do {
            while let chunk = try autoreleasepool(invoking: { try file.read(upToCount: 1024 * 1024) }),
                  !chunk.isEmpty {
                sha.update(data: chunk)
            }
        } catch { return false }
        return sha.finalize().map { String(format: "%02x", $0) }.joined() == expected
    }

    enum Issue: Error { case download, integrity, unexpectedFiles }

    func prepare(
        downloading: @Sendable () -> Void = {},
        fetch: @Sendable (URL) async throws -> URL = ModelStore.download
    ) async throws -> URL {
        let files = FileManager.default
        for (path, expected) in ModelPin.hashes.sorted(by: { $0.key < $1.key }) {
            try Task.checkCancellation()
            let dest = directory.appending(path: path)
            if Self.matches(dest, expected) { continue }
            let parent = dest.deletingLastPathComponent()
            try files.createDirectory(at: parent, withIntermediateDirectories: true)
            let staging = parent.appending(path: ".\(UUID().uuidString)")
            defer { try? files.removeItem(at: staging) }
            if let source = seed?.appending(path: path), files.fileExists(atPath: source.path) {
                // APFS can clone this without allocating another set of weights.
                try? files.copyItem(at: source, to: staging)
            }
            if !Self.matches(staging, expected) {
                try? files.removeItem(at: staging)
                downloading()
                let remote = URL(string: "https://huggingface.co/\(ModelPin.repository)/resolve/\(ModelPin.revision)/\(path)")!
                let temp = try await fetch(remote)
                defer { try? files.removeItem(at: temp) }
                try files.moveItem(at: temp, to: staging)
                guard Self.matches(staging, expected) else { throw Issue.integrity }
            }
            guard rename(staging.path, dest.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        }
        // loadLocal also looks for optional components. Never load an unpinned one.
        for path in try files.subpathsOfDirectory(atPath: directory.path) where !path.contains("/.") && !path.hasPrefix(".") {
            let attributes = try files.attributesOfItem(atPath: directory.appending(path: path).path)
            let type = attributes[.type] as? FileAttributeType
            guard type == .typeDirectory || (type == .typeRegular && ModelPin.hashes[path] != nil)
            else { throw Issue.unexpectedFiles }
        }
        return directory
    }

    private static func download(_ url: URL) async throws -> URL {
        let (temporary, response) = try await URLSession.shared.download(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Issue.download }
        return temporary
    }
}

actor Speech {
    private var decoder: AsrManager?

    func prepare(store: ModelStore = .standard, downloading: @Sendable () -> Void = {}) async throws {
        guard decoder == nil else { return }
        AppLogger.minimumLevel = .fault
        AppLogger.mirrorsToConsole = false
        let folder = try await store.prepare(downloading: downloading)
        let models = try AsrModels.loadLocal(from: folder, version: .v3)
        let manager = AsrManager(config: ASRConfig(parallelChunkConcurrency: 1), models: models)
        var state = try TdtDecoderState(decoderLayers: AsrModelVersion.v3.decoderLayers)
        _ = try await manager.transcribe([Float](repeating: 0, count: 16000), decoderState: &state)
        decoder = manager
    }

    func recognize(_ audio: [Float]) async throws -> String {
        try Task.checkCancellation()
        guard let decoder else { throw ASRError.notInitialized }
        guard !audio.isEmpty else { return "" }
        var samples = audio
        let minimum = ASRConstants.minimumRequiredSamples(forSampleRate: 16000)
        if samples.count < minimum {
            samples.append(contentsOf: repeatElement(0, count: minimum - samples.count))
        }
        var state = try TdtDecoderState(decoderLayers: AsrModelVersion.v3.decoderLayers)
        let result = try await decoder.transcribe(samples, decoderState: &state)
        try Task.checkCancellation()
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
