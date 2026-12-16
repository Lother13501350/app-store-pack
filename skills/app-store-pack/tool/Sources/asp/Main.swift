import Foundation
import PackKit

struct Command {
    var name: String
    var summary: String
    var usage: String
    var run: @MainActor ([String]) async throws -> Void
}

@main
struct Main {
    static let version = "0.1.0-dev"

    @MainActor static let commands: [Command] = [
        Command(
            name: "check", summary: "check screenshots, previews and store text against Apple's requirements",
            usage: "asp check <folder or files…> [--json]", run: runCheck),
        Command(
            name: "specs", summary: "print the sizes Apple accepts, or compare them with Apple's live pages",
            usage: "asp specs [--live]", run: runSpecs),
    ]

    @MainActor
    static func main() async {
        var words = Array(CommandLine.arguments.dropFirst())
        guard let name = words.first, !["help", "--help", "-h"].contains(name) else {
            printHelp()
            return
        }
        if ["version", "--version"].contains(name) {
            print(version)
            return
        }
        words.removeFirst()
        guard let command = commands.first(where: { $0.name == name }) else {
            fail("unknown command \"\(name)\"; run asp help", code: 64)
        }
        if words.contains("--help") {
            print("\(command.summary)\n\n  \(command.usage)")
            return
        }
        do {
            try await command.run(words)
        } catch {
            fail(error.localizedDescription, code: 1)
        }
    }

    @MainActor
    static func printHelp() {
        print("asp \(version) — record, design and package everything an App Store listing needs\n")
        for command in commands {
            print("  \(command.name.padding(toLength: 10, withPad: " ", startingAt: 0))\(command.summary)")
        }
        print("\nasp <command> --help shows its options.")
    }
}

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data("asp: \(message)\n".utf8))
    exit(code)
}

func fileURL(_ path: String) -> URL {
    URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
}
