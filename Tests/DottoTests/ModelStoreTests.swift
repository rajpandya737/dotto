import Foundation
import Testing
@testable import Dotto

@Test func integrityFailureIsNeverPublished() async throws {
    let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temp) }
    let store = ModelStore(directory: temp, seed: nil)
    do {
        _ = try await store.prepare { } fetch: { request in
            #expect(request.host == "huggingface.co")
            #expect(request.path.contains("/resolve/\(ModelPin.revision)/"))
            let broken = temp.appending(path: "partial")
            try Data([1, 2, 3]).write(to: broken)
            return broken
        }
        Issue.record("Accepted a broken model")
    } catch ModelStore.Issue.integrity {
        let first = try #require(ModelPin.hashes.keys.sorted().first)
        #expect(!FileManager.default.fileExists(atPath: temp.appending(path: first).path))
    }
}

@Test func fileDigestIsExact() throws {
    let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temp) }
    try Data("abc".utf8).write(to: temp)
    #expect(ModelStore.matches(temp, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"))
    #expect(!ModelStore.matches(temp, ""))
    #expect(ModelPin.hashes.count == 21)
}
