import Foundation
import PackKit

@MainActor
func runCheck(_ words: [String]) async throws {
    let arguments = try Arguments(words, flags: ["json"])
    guard !arguments.positional.isEmpty else { throw PackError("nothing to check; give a folder or files") }
    let specs = try AppleSpecs.load()
    var results: [CheckResult] = []
    for path in arguments.positional {
        let url = fileURL(path)
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else {
            throw PackError("no such file: \(path)")
        }
        if isFolder.boolValue {
            results += try await checkFolder(url, specs: specs)
        } else if let result = await checkFile(url, specs: specs) {
            results.append(result)
        } else {
            throw PackError("\(path) is not a screenshot, a preview or a store text file")
        }
    }
    guard !results.isEmpty else { throw PackError("found no screenshots, previews or store text there") }

    if arguments.has("json") {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        print(String(decoding: try encoder.encode(results), as: UTF8.self))
    } else {
        printReport(results)
    }
    if results.contains(where: { !$0.passed }) { exit(1) }
}

private func printReport(_ results: [CheckResult]) {
    for result in results {
        let facts = result.facts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        print("\(result.passed ? "ok  " : "FAIL") \(result.file)  [\(result.kind)] \(facts)")
        for error in result.errors { print("       error: \(error)") }
        for warning in result.warnings { print("       warning: \(warning)") }
    }
    let failed = results.filter { !$0.passed }.count
    print(failed == 0 ? "\nAll \(results.count) checks passed." : "\n\(failed) of \(results.count) checks failed.")
}

@MainActor
func runSpecs(_ words: [String]) async throws {
    let arguments = try Arguments(words, flags: ["live"])
    let specs = try AppleSpecs.load()
    guard arguments.has("live") else {
        print("Checked against Apple's pages on \(specs.checkedAt)\n\nScreenshots")
        for display in specs.screenshots.classes {
            let mark = display.required == true ? "required" : display.requiredFrom.map { "required from \($0)" } ?? ""
            print(
                "  \(pad(display.id, 18))\(pad(display.portrait.map(\.description).joined(separator: ", "), 58))\(mark)"
            )
        }
        print("\nApp previews (\(Int(specs.previews.minSeconds))–\(Int(specs.previews.maxSeconds)) s, at most 30 fps)")
        for display in specs.previews.classes {
            print("  \(pad(display.id, 18))\(display.portrait.map(\.description).joined(separator: ", "))")
        }
        return
    }
    var drifts: [SpecWatch.Drift] = []
    for (key, compare) in [("screenshots", SpecWatch.screenshotDrift), ("previews", SpecWatch.previewDrift)] {
        guard let url = specs.sources[key] else { throw PackError("no source URL for \(key)") }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw PackError("\(url) did not answer") }
        drifts.append(compare(String(decoding: data, as: UTF8.self), specs))
    }
    for drift in drifts {
        if drift.isEmpty {
            print("\(drift.page): unchanged")
            continue
        }
        print("\(drift.page): CHANGED")
        if !drift.added.isEmpty { print("  new sizes: \(drift.added.map(\.description).joined(separator: ", "))") }
        if !drift.removed.isEmpty { print("  gone: \(drift.removed.map(\.description).joined(separator: ", "))") }
        for phrase in drift.missingPhrases { print("  no longer says: \(phrase)") }
    }
    // A code of its own, so that a script can tell a change from a page that did not load.
    if drifts.contains(where: { !$0.isEmpty }) { exit(3) }
}

private func pad(_ text: String, _ width: Int) -> String {
    text.count >= width ? text + " " : text + String(repeating: " ", count: width - text.count)
}
