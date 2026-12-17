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
            name: "doctor", summary: "check that this Mac and the device or simulator are ready",
            usage: "asp doctor [--simulator name]", run: runDoctor),
        Command(
            name: "inspect", summary: "open an app and list what is on screen, for writing a flow",
            usage:
                "asp inspect <bundle id> [--arguments \"-demo\"] [--wait 2] [--locale en-US] [--device name | --simulator name]",
            run: runInspect),
        Command(
            name: "shoot", summary: "operate an app through a flow while recording its screen",
            usage:
                "asp shoot <flow.json> [--locale en-US] [--device name | --simulator name] [--no-video] [--out folder] [--team id]",
            run: runShoot),
        Command(
            name: "render", summary: "turn the page you designed into screenshots in every language and size",
            usage:
                "asp render [page.html] [--locale en-US,zh-Hant] [--size iphone-6.3,iphone-6.9] [--landscape] [--out folder]",
            run: runRender),
        Command(
            name: "preview", summary: "cut an App Preview from your takes, in every language",
            usage: "asp preview [edit.json …] [--locale en-US,zh-Hant] [--out folder]", run: runPreview),
        Command(
            name: "pack", summary: "gather it all in one folder, ready to look through and upload",
            usage: "asp pack [AppStorePack] [--text fastlane/metadata] [--out folder]", run: runPack),
        Command(
            name: "check", summary: "check screenshots, previews and store text against Apple's requirements",
            usage: "asp check <folder or files…> [--json]", run: runCheck),
        Command(
            name: "specs", summary: "print the sizes Apple accepts, or compare them with Apple's live pages",
            usage: "asp specs [--live]", run: runSpecs),
    ]

    @MainActor
    static func main() async {
        // Agents read this through a pipe, and must see a line when it is printed.
        setvbuf(stdout, nil, _IOLBF, 0)
        Children.endWithThisProcess()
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
