import Foundation

@main
enum Install {
    private static let files = FileManager.default
    private static let revision = "aed02740059203c4a87495924f685de3722ae9ce"
    private static let base = "https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml/resolve/\(revision)"

    static func main() async {
        do {
            let args = CommandLine.arguments
            guard args.count == 3 else { throw Failure("Run ./install.sh.") }
            let target = URL(fileURLWithPath: args[2], isDirectory: true)
            switch args[1] {
            case "model": try await prepareModel(at: target)
            case "app":
                let source = URL(fileURLWithPath: args[0]).deletingLastPathComponent().appendingPathComponent("Dotto.app")
                if files.fileExists(atPath: target.path) {
                    _ = try files.replaceItemAt(target, withItemAt: source, options: .usingNewMetadataOnly)
                } else {
                    try files.moveItem(at: source, to: target)
                }
            default: throw Failure("Run ./install.sh.")
            }
        } catch {
            FileHandle.standardError.write(Data("Dotto installation failed. \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    // The cache can belong to other apps. Never overwrite a partial or different model.
    private static func prepareModel(at target: URL) async throws {
        let cached = files.fileExists(atPath: target.path)
        let stage = target.deletingLastPathComponent().appendingPathComponent(".dotto-\(UUID().uuidString)")
        if !cached {
            print("Downloading Parakeet TDT v3 from Hugging Face (about 461 MiB)…")
            try files.createDirectory(at: stage, withIntermediateDirectories: true)
        } else {
            print("Checking the cached Parakeet TDT v3 model…")
        }
        defer { if !cached { try? files.removeItem(at: stage) } }

        for (path, expected) in parakeetV3.sorted(by: { $0.key < $1.key }) {
            let file = (cached ? target : stage).appendingPathComponent(path)
            if !cached {
                print("Fetching \(path)…")
                let url = URL(string: "\(base)/\(path)")!
                let (download, response) = try await URLSession.shared.download(from: url)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                    throw Failure("Could not download \(path).")
                }
                try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try files.moveItem(at: download, to: file)
            }
            guard (try? matchesModelHash(file, expected: expected)) == true else {
                let hint = cached ? " Move the folder at \(target.path) aside and rerun ./install.sh." : " Retry ./install.sh."
                throw Failure("Missing or invalid \(path).\(hint)")
            }
        }
        if !cached { try files.moveItem(at: stage, to: target) }
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
}
