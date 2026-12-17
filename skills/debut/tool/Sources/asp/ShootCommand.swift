import AVFoundation
import Foundation
import PackKit

/// The skill's folder: the launcher passes it; a plain `swift run` finds it from this file.
func skillRoot() -> URL {
    if let path = ProcessInfo.processInfo.environment["ASP_ROOT"] { return URL(fileURLWithPath: path) }
    return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
}

private let targetOptions: Set<String> = ["device", "simulator", "team"]

/// `--simulator "iPhone 17 Pro Max"`, `--device "My iPhone"`, or the connected device when neither is given.
private func destination(_ arguments: Arguments) throws -> Device {
    if wantsSimulator(arguments) {
        return try Devices.chooseSimulator(arguments["simulator"], from: Devices.simulators())
    }
    return try Devices.choose(arguments["device"], from: Devices.physical())
}

private func wantsSimulator(_ arguments: Arguments) -> Bool {
    arguments["simulator"] != nil || arguments.has("any-simulator")
}

private func team(_ arguments: Arguments, for device: Device) throws -> String? {
    if device.kind == .simulator { return nil }
    if let team = arguments["team"] ?? ProcessInfo.processInfo.environment["ASP_TEAM"] { return team }
    let teams = try Signing.teams()
    guard teams.count <= 1 else {
        throw PackError("this Mac can sign for \(teams.joined(separator: ", ")); choose one with --team")
    }
    return teams.first
}

@MainActor
func runShoot(_ words: [String]) async throws {
    let arguments = try Arguments(
        words, options: targetOptions.union(["locale", "out"]), flags: ["any-simulator", "no-video"])
    let file = fileURL(try arguments.require(0, "a flow file"))
    let flow: Flow
    do {
        flow = try JSONDecoder().decode(Flow.self, from: Data(contentsOf: file))
    } catch let error as DecodingError {
        throw PackError("\(file.lastPathComponent): \(explain(error))")
    }
    let device = try destination(arguments)
    let shoot = Shoot(
        flow: flow, device: device, locale: arguments["locale"], recordsVideo: !arguments.has("no-video"),
        team: try team(arguments, for: device), skillRoot: skillRoot(),
        output: fileURL(arguments["out"] ?? "AppStorePack/takes"))
    let (take, folder) = try await shoot.run { print($0) }
    print("\nTake: \(folder.path)")
    if let video = take.video { print("  \(video) \(take.videoSize?.description ?? "")") }
    for shot in take.shots { print("  \(shot)") }
    for moment in take.moments where moment.kind == "mark" {
        print("  \(String(format: "%6.2f s", moment.time))  \(moment.name)")
    }
}

@MainActor
func runInspect(_ words: [String]) async throws {
    let arguments = try Arguments(
        words, options: targetOptions.union(["locale", "out", "arguments", "wait"]), flags: ["any-simulator"])
    let bundleID = try arguments.require(0, "the app's bundle identifier")
    let device = try destination(arguments)
    let flow = Flow(
        id: "inspect", bundleID: bundleID,
        launch: .init(arguments: arguments["arguments"]?.split(separator: " ").map(String.init)),
        steps: [.hold(try arguments.number("wait") ?? 2), .inspect("screen")])
    let shoot = Shoot(
        flow: flow, device: device, locale: arguments["locale"], recordsVideo: false,
        team: try team(arguments, for: device),
        skillRoot: skillRoot(), output: fileURL(arguments["out"] ?? "AppStorePack/takes"))
    let (_, folder) = try await shoot.run { print($0) }
    print("\nElements: \(folder.path)/inspect-screen.txt\nPicture:  \(folder.path)/inspect-screen.png")
}

@MainActor
func runDoctor(_ words: [String]) async throws {
    let arguments = try Arguments(words, options: ["simulator"], flags: ["any-simulator"])
    var ready = true
    func line(_ ok: Bool, _ what: String, _ fix: String? = nil) {
        print("\(ok ? "ok  " : "FIX ") \(what)")
        if !ok, let fix { print("       \(fix)") }
        if !ok { ready = false }
    }
    let xcode = try Shell.xcrun(["xcodebuild", "-version"])
    line(
        xcode.status == 0, xcode.text.split(separator: "\n").first.map(String.init) ?? "Xcode",
        "Install Xcode from the App Store, open it once, then: sudo xcode-select -s /Applications/Xcode.app")
    if wantsSimulator(arguments) {
        // A simulator needs neither a certificate nor an iPhone.
        do {
            let simulator = try destination(arguments)
            line(true, "\(simulator.name) simulator, iOS \(simulator.system ?? "?"), \(simulator.udid)")
        } catch {
            line(false, error.localizedDescription)
        }
    } else {
        try checkSigningAndDevices(line)
    }
    let home = FileManager.default.homeDirectoryForCurrentUser
    let free =
        try home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        .volumeAvailableCapacityForImportantUsage ?? 0
    line(free > 3_000_000_000, "\(free / 1_000_000_000) GB free", "A pack needs about 3 GB while it is being made")
    print(ready ? "\nReady." : "\nFix the lines marked FIX, then run asp doctor again.")
    if !ready { exit(1) }
}

@MainActor
private func checkSigningAndDevices(_ line: (Bool, String, String?) -> Void) throws {
    let teams = try Signing.teams()
    line(
        !teams.isEmpty, teams.isEmpty ? "No development certificate" : "Can sign for \(teams.joined(separator: ", "))",
        "Xcode → Settings → Accounts: add your Apple account, then Manage Certificates → + → Apple Development")
    let devices = try Devices.physical()
    for device in devices {
        switch device.connection {
        case .usb: line(true, "\(device.summary) on USB", nil)
        case .network: line(true, "\(device.summary) on the network; if it drops out, connect it by USB", nil)
        case .none: print("--   \(device.summary) is not connected")
        }
    }
    if !devices.contains(where: { $0.connection != .none }) {
        line(
            false, "No iPhone or iPad is connected",
            """
            Connect one by USB, unlock it, tap Trust, and turn on Settings → Privacy & Security → Developer Mode.
                   Without one, a simulator can record too: asp doctor --simulator "iPhone 17"
            """)
    }
}
