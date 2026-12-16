import Foundation

/// Records a device's or simulator's screen while something else operates it.
public final class ScreenRecorder: @unchecked Sendable {
    public struct Started: Equatable, Sendable {
        /// Seconds since 1970 on this Mac's clock.
        public var time: Double
        public var size: PixelSize?
    }

    private let device: Device
    private let output: URL
    private let work: URL
    private var process: Process?

    private var log: URL { work.appending(path: "recorder.log") }
    private var stopFile: URL { work.appending(path: "recorder.stop") }

    public init(device: Device, output: URL, work: URL) {
        self.device = device
        self.output = output
        self.work = work
    }

    /// Starts recording and returns once frames are arriving.
    public func start(onAsk: () -> Void) throws -> Started {
        for file in [log, stopFile, output] { try? FileManager.default.removeItem(at: file) }
        return try device.kind == .simulator ? startSimulator() : startDevice(onAsk: onAsk)
    }

    /// Ends the recording and waits for the file.
    public func stop() throws {
        guard let process else { return }
        if device.kind == .simulator {
            process.interrupt()
            process.waitUntilExit()
        } else {
            FileManager.default.createFile(atPath: stopFile.path, contents: nil)
            process.waitUntilExit()
            let last = try lines().last ?? ""
            guard last.hasPrefix("DONE") else { throw PackError("the recording did not finish: \(last)") }
        }
        self.process = nil
        guard FileManager.default.fileExists(atPath: output.path) else {
            throw PackError("the recording was not written")
        }
    }

    // MARK: - Simulator

    private func startSimulator() throws -> Started {
        // A clean status bar, as in Apple's own pictures.
        try Shell.xcrun([
            "simctl", "status_bar", device.udid, "override", "--time", "9:41", "--dataNetwork", "wifi", "--wifiMode",
            "active",
            "--wifiBars", "3", "--cellularMode", "active", "--cellularBars", "4", "--batteryState", "charged",
            "--batteryLevel", "100",
        ])
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["simctl", "io", device.udid, "recordVideo", "--codec", "h264", "--force", output.path]
        process.standardError = try FileHandle(forWritingTo: log)
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        self.process = process
        try wait(60, "the simulator did not start recording") {
            try lines().contains { $0.contains("Recording started") }
        }
        return Started(time: Date().timeIntervalSince1970, size: nil)
    }

    // MARK: - Device

    private func startDevice(onAsk: () -> Void) throws -> Started {
        guard device.connection == .usb else {
            throw PackError("\(device.name) is not connected by USB; its screen can only be recorded over a cable")
        }
        let app = try Self.recorderApp()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        // -W waits for the app to quit, so this process lives as long as the recording.
        process.arguments = [
            "-n", "-W", "-g", app.path, "--args", output.path, log.path, stopFile.path, device.udid, "\(getpid())",
            "\(getpid())",
        ]
        try process.run()
        self.process = process

        var asked = false
        var started: Started?
        try wait(200, "the recorder did not start") {
            for line in try lines() {
                if line == "ASKING", !asked {
                    asked = true
                    onAsk()
                }
                if let problem = Self.problem(line, device: device) { throw PackError(problem) }
                if let found = Self.parseStart(line) { started = found }
            }
            return started != nil
        }
        guard let started else { throw PackError("the recorder did not start") }
        return started
    }

    static func parseStart(_ line: String) -> Started? {
        let words = line.split(separator: " ")
        guard words.count == 3, words[0] == "START", let time = Double(words[1]) else { return nil }
        let size = words[2].split(separator: "x").compactMap { Int($0) }
        return Started(time: time, size: size.count == 2 ? PixelSize(size[0], size[1]) : nil)
    }

    static func problem(_ line: String, device: Device) -> String? {
        switch line.split(separator: " ").first {
        case "DENIED":
            "recording needs the camera permission: System Settings → Privacy & Security → Camera → turn on \"App Store Pack Recorder\", then run this again"
        case "NO_DEVICE", "NO_FRAMES":
            "this Mac cannot see \(device.name)'s screen; unlock it, keep it on the cable, and close QuickTime if it is recording"
        case "BUSY", "WRITE_FAILED": "the recorder stopped: \(line)"
        default: nil
        }
    }

    private func lines() throws -> [String] {
        guard let text = try? String(contentsOf: log, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map(String.init)
    }

    private func wait(_ seconds: Double, _ message: String, until done: () throws -> Bool) throws {
        let end = Date().addingTimeInterval(seconds)
        while try !done() {
            if Date() > end {
                process?.terminate()
                throw PackError(message)
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    /// The recorder wrapped as an app, so that macOS asks for the camera in its name and remembers the answer,
    /// whichever terminal or agent started it.
    static func recorderApp() throws -> URL {
        guard let tool = Bundle.main.executableURL?.resolvingSymlinksInPath() else {
            throw PackError("cannot find the tool itself")
        }
        let binary = tool.deletingLastPathComponent().appending(path: "asp-recorder")
        let data = try Data(contentsOf: binary)
        let app = try Caches.folder("recorder").appending(path: "App Store Pack Recorder.app")
        let inside = app.appending(path: "Contents/MacOS/asp-recorder")
        let source = app.appending(path: "Contents/Resources/source")
        let version = "\(data.count)-\(data.suffix(4096).reduce(into: UInt64(5381)) { $0 = $0 &* 33 &+ UInt64($1) })"
        if (try? String(contentsOf: source, encoding: .utf8)) == version { return app }

        try? FileManager.default.removeItem(at: app)
        for folder in [inside, source] {
            try FileManager.default.createDirectory(
                at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try FileManager.default.copyItem(at: binary, to: inside)
        try Data(version.utf8).write(to: source)
        let info: [String: Any] = [
            "CFBundleExecutable": "asp-recorder", "CFBundleIdentifier": "io.github.app-store-pack.recorder",
            "CFBundleName": "App Store Pack Recorder", "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "1", "LSMinimumSystemVersion": "14.0", "LSUIElement": true,
            "NSCameraUsageDescription":
                "macOS treats the screen of a connected iPhone or iPad as a camera. This records your app while it is being shown.",
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appending(path: "Contents/Info.plist"))
        // Signed with the developer's certificate when there is one: the permission then survives updates.
        let identities = try Shell.run("/usr/bin/security", ["find-identity", "-v", "-p", "codesigning"]).text
        let identity = identities.firstMatch(of: /([0-9A-F]{40}) "Apple Development/).map { String($0.1) } ?? "-"
        var signed = try Shell.run("/usr/bin/codesign", ["--force", "--sign", identity, app.path])
        if signed.status != 0, identity != "-" {
            signed = try Shell.run("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
        }
        guard signed.status == 0 else { throw PackError("could not sign the recorder: \(signed.text)") }
        return app
    }
}
