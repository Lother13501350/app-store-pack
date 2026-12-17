import Foundation
import PackKit

@MainActor
func runPack(_ words: [String]) async throws {
    let arguments = try Arguments(words, options: ["text", "out"])
    let source = fileURL(arguments.positional.first ?? "AppStorePack").standardizedFileURL
    let text = try arguments["text"].map { path in
        guard FileManager.default.fileExists(atPath: fileURL(path).path) else {
            throw PackError("no such folder: \(path)")
        }
        return fileURL(path)
    }
    let output = (arguments["out"].map(fileURL) ?? source.appending(path: "pack")).standardizedFileURL
    let result = try await Pack(source, text: text, specs: try AppleSpecs.load()).build(into: output)
    printReport(result.checks)
    for note in result.notes { print("note \(note)") }
    print("\nThe pack: \(result.folder.path)")
    print("  look through it: \(result.folder.appending(path: "index.html").path)")
    print("  how to upload it: \(result.folder.appending(path: "UPLOAD.md").path)")
    if result.checks.contains(where: { !$0.passed }) { exit(1) }
}
