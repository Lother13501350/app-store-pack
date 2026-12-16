import Foundation

/// Runs a flow once while the device records its own screen, and leaves a take behind.
public struct Shoot: Sendable {
    public var flow: Flow
    public var device: Device
    public var locale: String?
    public var recordsVideo: Bool
    public var team: String?
    public var skillRoot: URL
    /// Takes go to `<output>/<flow id>/<locale>`.
    public var output: URL

    public init(
        flow: Flow, device: Device, locale: String?, recordsVideo: Bool, team: String?, skillRoot: URL, output: URL
    ) {
        self.flow = flow
        self.device = device
        self.locale = locale
        self.recordsVideo = recordsVideo
        self.team = team
        self.skillRoot = skillRoot
        self.output = output
    }

    /// The connection to the device failed, not the flow.
    private struct Lost: Error { var what: String }

    public func run(say: @escaping @Sendable (String) -> Void) async throws -> (take: Take, folder: URL) {
        do {
            return try await runOnce(say: say)
        } catch let lost as Lost {
            say("\(device.name) \(lost.what); trying once more")
        }
        do {
            return try await runOnce(say: say)
        } catch let lost as Lost {
            let advice =
                device.connection == .network
                ? "It was reached over the network, which can drop: connect it by USB" : "Unlock it, reconnect it"
            throw PackError("\(device.name) \(lost.what), twice. \(advice) and run this again")
        }
    }

    private func runOnce(say: @escaping @Sendable (String) -> Void) async throws -> (take: Take, folder: URL) {
        let problems = flow.problems
        guard problems.isEmpty else { throw PackError("the flow has problems:\n" + problems.joined(separator: "\n")) }

        let folder = output.appending(path: flow.id).appending(path: locale ?? "default")
        let work = folder.appending(path: ".work")
        // Whatever happens next, this folder must not describe an earlier run.
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        // The uncut recording shows the person's home screen. It never enters their project, not even when this is
        // interrupted and cannot clean up.
        let scratch = FileManager.default.temporaryDirectory.appending(path: "asp-take-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let results = scratch.appending(path: "result.xcresult")
        let attached = scratch.appending(path: "attachments")

        if device.kind == .simulator {
            let boot = try Shell.xcrun(["simctl", "bootstatus", device.udid, "-b"])
            guard boot.status == 0 else { throw PackError("the simulator did not start: \(boot.text)") }
            // A clean status bar, as in Apple's own pictures.
            try Shell.xcrun([
                "simctl", "status_bar", device.udid, "override", "--time", "9:41", "--dataNetwork", "wifi",
                "--wifiMode", "active", "--wifiBars", "3", "--cellularMode", "active", "--cellularBars", "4",
                "--batteryState", "discharging", "--batteryLevel", "100",
            ])
            // XCTest sometimes fails to end a copy left running by an earlier take. This does nothing when there is none.
            try Shell.xcrun(["simctl", "terminate", device.udid, flow.bundleID])
        }
        say("preparing the runner for \(device.summary)")
        let runner = Runner(skillRoot: skillRoot, device: device, team: team)
        let xctestrun = try runner.build()

        let log = EventLog()
        let count = flow.steps.count
        let steps = flow.steps
        let finished = try runner.run(
            flow, language: locale, locale: locale?.replacingOccurrences(of: "-", with: "_"), records: recordsVideo,
            with: xctestrun, results: results
        ) { line in
            guard let event = log.read(line) else { return }
            switch event.kind {
            case "step":
                if let number = Int(event.name) { say("step \(number) of \(count): \(steps[number - 1].kind)") }
            case "failed": say(event.name)
            default: break
            }
        }
        try Data(finished.text.utf8).write(to: work.appending(path: "xcodebuild.log"))

        let files = (try? Attachment.export(from: results, to: attached)) ?? []
        var events = log.events
        if let file = files.first(where: { $0.name == FlowEvent.attachment })?.file,
            let all = try? JSONDecoder().decode(
                [FlowEvent].self, from: Data(contentsOf: attached.appending(path: file)))
        {
            // The attachment is complete even when a line of output went missing.
            events = all
        }
        let shots = try collect(files, from: attached, into: folder)

        guard !finished.stalled else {
            let step =
                events.last { $0.kind == "step" }.map { " after step \($0.name) began" } ?? " before the first step"
            throw Lost(what: "stopped answering\(step)")
        }
        if finished.status != 0, !events.contains(where: { $0.kind == "failed" }),
            Runner.lostConnection(in: finished.text)
        {
            throw Lost(what: "lost its connection")
        }
        guard finished.status == 0 else {
            let reason = events.last { $0.kind == "failed" }?.name ?? Runner.errors(in: finished.text)
            let seen =
                files.contains { $0.name == "inspect-failure.txt" }
                ? "\nWhat was on screen: \(folder.path)/inspect-failure.txt and .png" : ""
            throw PackError("the flow stopped: \(reason)\(seen)")
        }
        guard let launched = events.first(where: { $0.kind == "state" && $0.name == "launched" })?.time,
            let ended = events.last?.time
        else { throw PackError("the runner did not report what it did; the log is \(work.path)/xcodebuild.log") }
        var take = Take(
            flow: flow.id, locale: locale, device: Take.Source(device), recordedAt: Date(), shots: shots,
            moments: Take.moments(events, from: launched))
        if recordsVideo {
            guard let source = files.first(where: \.isVideo), let began = source.time else {
                throw Lost(what: "could not send its recording")
            }
            say("cutting the recording")
            take.video = "recording.mov"
            take.videoSize = try await Recording.cut(
                attached.appending(path: source.file), from: launched - began, to: ended - began,
                into: folder.appending(path: "recording.mov"), say: say)
        }
        try take.write(to: folder)
        return (take, folder)
    }

    /// Moves screenshots and element trees next to the take.
    private func collect(_ files: [Attachment], from source: URL, into folder: URL) throws -> [String] {
        let shots = folder.appending(path: "shots")
        try? FileManager.default.removeItem(at: shots)
        var names: [String] = []
        for attachment in files.sorted(by: { $0.name < $1.name }) {
            let name = attachment.name
            let target: URL
            if name.hasPrefix("shot-") {
                try FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
                let short = String(name.dropFirst("shot-".count))
                names.append("shots/\(short)")
                target = shots.appending(path: short)
            } else if name.hasPrefix("inspect-") {
                target = folder.appending(path: name)
            } else {
                continue
            }
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.copyItem(at: source.appending(path: attachment.file), to: target)
        }
        return names
    }
}
