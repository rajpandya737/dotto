import Foundation
import Security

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
                    let compatible = matchesInstalledIdentity(source, installed: target)
                    _ = try files.replaceItemAt(target, withItemAt: source, options: .usingNewMetadataOnly)
                    if !compatible {
                        print("The app signature changed. macOS may ask you to approve Dotto again.")
                    }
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

    // macOS checks the new code against the previous app's designated requirement.
    // This predicts when an update may need approval without reading any privacy settings.
    private static func matchesInstalledIdentity(_ update: URL, installed: URL) -> Bool {
        var oldCode, newCode: SecStaticCode?
        var requirement: SecRequirement?
        let flags = SecCSFlags(rawValue: 0)
        guard SecStaticCodeCreateWithPath(installed as CFURL, flags, &oldCode) == errSecSuccess,
              let oldCode, SecCodeCopyDesignatedRequirement(oldCode, flags, &requirement) == errSecSuccess,
              let requirement, SecStaticCodeCreateWithPath(update as CFURL, flags, &newCode) == errSecSuccess,
              let newCode else { return false }
        return SecStaticCodeCheckValidity(newCode, flags, requirement) == errSecSuccess
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
}
