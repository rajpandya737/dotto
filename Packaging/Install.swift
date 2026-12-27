import Foundation

@main
enum Install {
    static func main() async {
        let files = FileManager.default
        do {
            let args = CommandLine.arguments
            guard args.count == 3 else { throw Failure("Run ./install.sh.") }
            let target = URL(fileURLWithPath: args[2], isDirectory: true)
            switch args[1] {
            case "model":
                print(files.fileExists(atPath: target.path)
                      ? "Checking the cached Parakeet TDT v3 model…"
                      : "Downloading Parakeet TDT v3 from Hugging Face (about 461 MiB)…")
                try await ModelStore.prepare(at: target, allowDownload: true) { print("Fetching \($0)…") }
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

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
}
