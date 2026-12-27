import Foundation

/// Both the source installer and the app use the same pinned model and hashes.
enum ModelStore {
    private static let revision = "aed02740059203c4a87495924f685de3722ae9ce"
    private static let base = "https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml/resolve/\(revision)"

    enum Failure: LocalizedError {
        case needsDownload, download(String), invalidCache(URL)

        var errorDescription: String? {
            switch self {
            case .needsDownload: "Parakeet TDT v3 is not installed."
            case .download(let path): "Could not download and verify \(path). Check your connection and try again."
            case .invalidCache(let url):
                "The cached model is incomplete or damaged. Move this folder aside and reopen Dotto to download a fresh copy.\n\n\(url.path)"
            }
        }
    }

    static func prepare(at target: URL, allowDownload: Bool = false,
                        progress: @Sendable (String) -> Void = { _ in }) async throws {
        let files = FileManager.default
        if files.fileExists(atPath: target.path) {
            for (path, hash) in parakeetV3 {
                guard (try? matchesModelHash(target.appendingPathComponent(path), expected: hash)) == true else {
                    throw Failure.invalidCache(target)
                }
            }
            return
        }
        guard allowDownload else { throw Failure.needsDownload }

        // Never replace a shared cache or expose a partial download to another app.
        let stage = target.deletingLastPathComponent().appendingPathComponent(".dotto-\(UUID().uuidString)")
        try files.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: stage) }
        for (path, hash) in parakeetV3.sorted(by: { $0.key < $1.key }) {
            try Task.checkCancellation()
            progress(path)
            let url = URL(string: "\(base)/\(path)")!
            let (download, response) = try await URLSession.shared.download(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  try matchesModelHash(download, expected: hash) else { throw Failure.download(path) }
            let file = stage.appendingPathComponent(path)
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.moveItem(at: download, to: file)
        }
        try files.moveItem(at: stage, to: target)
    }
}
