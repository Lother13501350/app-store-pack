import CryptoKit
import Foundation

/// Where the tool keeps what it builds. The skill's own folder may be read-only.
public enum Caches {
    public static func folder(_ name: String) throws -> URL {
        let base = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Caches/app-store-pack")
        let url = base.appending(path: name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

/// Builds and starts the test bundle that operates an app on a device or simulator.
public struct Runner: Sendable {
    /// The skill's `runner` folder.
    public var project: URL
    public var device: Device
    public var team: String?

    public init(skillRoot: URL, device: Device, team: String?) {
        project = skillRoot.appending(path: "runner")
        self.device = device
        self.team = team
    }

    private var destination: String {
        "platform=\(device.kind == .simulator ? "iOS Simulator" : "iOS"),id=\(device.udid)"
    }

    /// Builds the runner unless this exact one is already built, and returns the file that starts it.
    public func build() throws -> URL {
        let key = try fingerprint()
        let folder = try Caches.folder("runner/\(key)")
        let products = folder.appending(path: "Build/Products")
        // Xcode writes the file before it has signed everything, so only a build that ended well counts.
        let finished = folder.appending(path: ".finished")
        if FileManager.default.fileExists(atPath: finished.path), let ready = try? xctestrun(in: products) {
            return ready
        }

        var arguments = [
            "build-for-testing", "-project", project.appending(path: "Runner.xcodeproj").path, "-scheme", "Runner",
            "-destination", destination, "-derivedDataPath", folder.path,
        ]
        if device.kind == .device {
            guard let team else {
                throw PackError("no development team; sign in to Xcode → Settings → Accounts, or pass --team")
            }
            // The identifier must be unique across Apple's developer accounts, so it carries the team's own ID.
            arguments += [
                "-allowProvisioningUpdates", "DEVELOPMENT_TEAM=\(team)",
                "PRODUCT_BUNDLE_IDENTIFIER=io.github.app-store-pack.runner.\(team.lowercased())",
            ]
        } else {
            arguments += ["CODE_SIGNING_ALLOWED=NO"]
        }
        let output = try Shell.xcrun(["xcodebuild"] + arguments)
        guard output.status == 0 else {
            throw PackError("the runner did not build:\n" + Self.errors(in: output.text))
        }
        let built = try xctestrun(in: products)
        try Data().write(to: finished)
        return built
    }

    /// Runs a flow and returns the result bundle. Lines of output go to `onLine` as they come.
    public func run(
        _ flow: Flow, language: String?, locale: String?, records: Bool, with xctestrun: URL, results: URL,
        onLine: @escaping @Sendable (String) -> Void
    ) throws -> Shell.Output {
        try? FileManager.default.removeItem(at: results)
        let settings = try Self.settings(from: xctestrun, records: records)
        defer { try? FileManager.default.removeItem(at: settings) }
        // xcodebuild hands variables with this prefix to the test, without the prefix.
        var environment = ["TEST_RUNNER_ASP_FLOW": try JSONEncoder().encode(flow).base64EncodedString()]
        environment["TEST_RUNNER_ASP_LANGUAGE"] = language
        environment["TEST_RUNNER_ASP_LOCALE"] = locale
        return try Shell.run(
            "/usr/bin/xcrun",
            [
                "xcodebuild", "test-without-building", "-xctestrun", settings.path, "-destination", destination,
                "-resultBundlePath", results.path, "-parallel-testing-enabled", "NO",
                // Otherwise a failure collects minutes of device logs.
                "-collect-test-diagnostics", "never",
            ], environment: environment, silence: 120 + (flow.steps.map(\.longest).max() ?? 0), onLine: onLine)
    }

    /// Asks XCTest to record the screen on the device itself. The file must stay beside the original, because the
    /// paths in it are relative.
    static func settings(from xctestrun: URL, records: Bool) throws -> URL {
        var format = PropertyListSerialization.PropertyListFormat.xml
        let plist = try PropertyListSerialization.propertyList(
            from: Data(contentsOf: xctestrun), options: [], format: &format)
        func apply(_ value: Any) -> Any {
            if let list = value as? [Any] { return list.map(apply) }
            guard var target = value as? [String: Any] else { return value }
            if target["TestBundlePath"] != nil {
                target["PreferredScreenCaptureFormat"] = records ? "screenRecording" : "screenshots"
                target["SystemAttachmentLifetime"] = records ? "keepAlways" : "keepNever"
                return target
            }
            return target.mapValues(apply)
        }
        let copy = xctestrun.deletingLastPathComponent().appending(path: "asp-\(UUID().uuidString).plist.xctestrun")
        try PropertyListSerialization.data(fromPropertyList: apply(plist), format: .xml, options: 0).write(to: copy)
        return copy
    }

    private func xctestrun(in products: URL) throws -> URL {
        let files = try FileManager.default.contentsOfDirectory(at: products, includingPropertiesForKeys: nil)
        guard
            let file = files.first(where: { $0.pathExtension == "xctestrun" && !$0.lastPathComponent.hasPrefix("asp-") }
            )
        else {
            throw PackError("the runner built without an .xctestrun file")
        }
        return file
    }

    /// Changes when the runner's sources, Xcode, the platform or the team change.
    private func fingerprint() throws -> String {
        var hash = SHA256()
        let sources = [
            project.appending(path: "FlowTests/FlowTests.swift"),
            project.appending(path: "Runner.xcodeproj/project.pbxproj"),
            project.deletingLastPathComponent().appending(path: "tool/Sources/PackKit/Flow.swift"),
        ]
        for file in sources { hash.update(data: try Data(contentsOf: file)) }
        let xcode = try Shell.xcrun(["xcodebuild", "-version"]).text
        // A development profile lists the devices it was made for, so each device gets its own build.
        let place = device.kind == .device ? device.udid : "simulator"
        hash.update(data: Data("\(xcode)|\(place)|\(team ?? "")".utf8))
        return hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Whether xcodebuild ended because it could no longer reach the device.
    static func lostConnection(in log: String) -> Bool {
        log.contains(
            /(?i)lost connection to|connection (to .{1,80} )?was (interrupted|lost)|device .{0,80}disconnected/)
    }

    /// The lines of an xcodebuild log worth reading.
    public static func errors(in log: String) -> String {
        if log.contains("Timed out while enabling automation mode") {
            return """
                the device did not allow UI automation. Keep it unlocked with the screen on, run this again, and enter \
                the passcode on the device when it asks to enable UI automation. Also check Settings → Developer → \
                Enable UI Automation
                """
        }
        let lines = log.split(separator: "\n").map(String.init)
        let wanted = lines.filter {
            $0.contains("error:") || $0.contains("encountered an error") || $0.contains("requires a development team")
                || $0.contains("is locked")
        }
        var seen = Set<String>()
        let unique = wanted.filter { seen.insert($0).inserted }
        return (unique.isEmpty ? lines.suffix(15) : unique.prefix(12)).joined(separator: "\n")
    }
}

/// A file a test attached to its result bundle.
public struct Attachment: Equatable, Sendable {
    /// The name the test gave it.
    public var name: String
    public var file: String
    /// Seconds since 1970 on the device's clock. For a recording, when it began.
    public var time: Double?

    public var isVideo: Bool { ["mp4", "mov"].contains((file as NSString).pathExtension.lowercased()) }

    public static func export(from results: URL, to folder: URL) throws -> [Attachment] {
        try? FileManager.default.removeItem(at: folder)
        let output = try Shell.xcrun([
            "xcresulttool", "export", "attachments", "--path", results.path, "--output-path", folder.path,
        ])
        guard output.status == 0 else { throw PackError("could not read the test's results: \(output.text)") }
        return try parse(manifest: Data(contentsOf: folder.appending(path: "manifest.json")))
    }

    static func parse(manifest data: Data) throws -> [Attachment] {
        struct Test: Decodable { var attachments: [Entry] }
        struct Entry: Decodable {
            var exportedFileName: String
            var suggestedHumanReadableName: String
            var timestamp: Double?
        }
        return try JSONDecoder().decode([Test].self, from: data).flatMap(\.attachments).map {
            Attachment(
                name: originalName($0.suggestedHumanReadableName), file: $0.exportedFileName, time: $0.timestamp)
        }
    }

    /// Xcode adds a counter and a UUID: `shot-home.png` comes back as `shot-home_0_6E1B….png`.
    static func originalName(_ name: String) -> String {
        name.replacing(/_\d+_[0-9A-Fa-f-]{36}/, with: "")
    }
}
