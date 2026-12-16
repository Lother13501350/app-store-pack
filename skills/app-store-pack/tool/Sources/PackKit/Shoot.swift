import Foundation

/// Runs a flow once, recording the screen, and leaves a take behind.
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

    public func run(say: @escaping @Sendable (String) -> Void) throws -> (take: Take, folder: URL) {
        let problems = flow.problems
        guard problems.isEmpty else { throw PackError("the flow has problems:\n" + problems.joined(separator: "\n")) }

        let folder = output.appending(path: flow.id).appending(path: locale ?? "default")
        let work = folder.appending(path: ".work")
        // Whatever happens next, this folder must not describe an earlier run.
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

        if device.kind == .simulator {
            let boot = try Shell.xcrun(["simctl", "bootstatus", device.udid, "-b"])
            guard boot.status == 0 else { throw PackError("the simulator did not start: \(boot.text)") }
            // A clean status bar, as in Apple's own pictures.
            try Shell.xcrun([
                "simctl", "status_bar", device.udid, "override", "--time", "9:41", "--dataNetwork", "wifi",
                "--wifiMode", "active", "--wifiBars", "3", "--cellularMode", "active", "--cellularBars", "4",
                "--batteryState", "charged", "--batteryLevel", "100",
            ])
            // XCTest sometimes fails to end a copy left running by an earlier take. This does nothing when there is none.
            try Shell.xcrun(["simctl", "terminate", device.udid, flow.bundleID])
        }
        say("preparing the runner for \(device.summary)")
        let runner = Runner(skillRoot: skillRoot, device: device, team: team)
        let xctestrun = try runner.build()

        let video = folder.appending(path: "recording.mov")
        let recorder = recordsVideo ? ScreenRecorder(device: device, output: video, work: work) : nil
        let started = try recorder?.start {
            say("macOS is asking for the camera: choose Allow (a device's screen counts as a camera)")
        }
        if recorder != nil { say("recording") }

        let log = EventLog()
        let count = flow.steps.count
        let steps = flow.steps
        let results = work.appending(path: "result.xcresult")
        let output = Result {
            try runner.run(
                flow, language: locale, locale: locale?.replacingOccurrences(of: "-", with: "_"), with: xctestrun,
                results: results
            ) { line in
                guard let event = log.read(line) else { return }
                switch event.kind {
                case "step":
                    if let number = Int(event.name) { say("step \(number) of \(count): \(steps[number - 1].kind)") }
                case "failed": say(event.name)
                default: break
                }
            }
        }
        try recorder?.stop()
        let finished = try output.get()
        try Data(finished.text.utf8).write(to: work.appending(path: "xcodebuild.log"))

        let files = (try? Attachments.export(from: results, to: work.appending(path: "attachments"))) ?? [:]
        var events = log.events
        if let file = files[FlowEvent.attachment],
            let all = try? JSONDecoder().decode([FlowEvent].self, from: Data(contentsOf: file))
        {
            // The attachment is complete even when a line of output went missing.
            events = all
        }
        let shots = try collect(files, into: folder)

        guard !finished.stalled else {
            let step =
                events.last { $0.kind == "step" }.map { " after step \($0.name) began" } ?? " before the first step"
            let advice =
                device.connection == .network
                ? "It was reached over the network, which can drop: connect it by USB" : "Unlock it, reconnect it"
            throw PackError("\(device.name) stopped answering\(step). \(advice) and run this again")
        }
        guard finished.status == 0 else {
            let reason = events.last { $0.kind == "failed" }?.name ?? Runner.errors(in: finished.text)
            let seen =
                files.keys.contains("inspect-failure.txt")
                ? "\nWhat was on screen: \(folder.path)/inspect-failure.txt and .png" : ""
            throw PackError("the flow stopped: \(reason)\(seen)")
        }
        let start = started?.time ?? events.first.map { $0.time + log.clockOffset } ?? 0
        let take = Take(
            flow: flow.id, locale: locale, device: device, recordedAt: Date(),
            video: recorder == nil ? nil : video.lastPathComponent,
            videoSize: started?.size, shots: shots,
            moments: EventLog.moments(events, offset: log.clockOffset, start: start))
        try take.write(to: folder)
        try? FileManager.default.removeItem(at: results)
        return (take, folder)
    }

    /// Moves screenshots and element trees next to the take.
    private func collect(_ files: [String: URL], into folder: URL) throws -> [String] {
        let shots = folder.appending(path: "shots")
        try? FileManager.default.removeItem(at: shots)
        var names: [String] = []
        for (name, file) in files.sorted(by: { $0.key < $1.key }) {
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
            try FileManager.default.copyItem(at: file, to: target)
        }
        return names
    }
}
