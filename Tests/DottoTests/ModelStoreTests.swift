import Foundation
import Testing
@testable import Dotto

struct ModelStoreTests {
    @Test func missingModelRequiresConsentBeforeWriting() async throws {
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try await ModelStore.prepare(at: target)
            Issue.record("A missing model should require permission to download")
        } catch ModelStore.Failure.needsDownload {
            #expect(!FileManager.default.fileExists(atPath: target.path))
        }
    }

    @Test func incompleteSharedCacheIsNeverReplaced() async throws {
        let files = FileManager.default
        let target = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: target, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: target) }
        let file = target.appendingPathComponent("parakeet_vocab.json")
        let original = Data("existing cache".utf8)
        try original.write(to: file)
        do {
            try await ModelStore.prepare(at: target, allowDownload: true)
            Issue.record("The partial model was accepted")
        } catch ModelStore.Failure.invalidCache(let path) {
            #expect(path == target)
            #expect(try files.contentsOfDirectory(atPath: target.path) == ["parakeet_vocab.json"])
            #expect(try Data(contentsOf: file) == original)
        }
    }
}
