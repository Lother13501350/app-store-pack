import AVFoundation
import Foundation
import Testing

@testable import PackKit

@Suite struct FlowTests {
    private func step(_ json: String) throws -> Step { try JSONDecoder().decode(Step.self, from: Data(json.utf8)) }

    @Test func anOffsetNeedsSomethingToTouch() throws {
        let beside = Target(id: "row", offset: [0, 9])
        let flow = Flow(
            id: "a", bundleID: "b", steps: [.tap(beside), .swipe(.up, on: beside), .wait(beside, timeout: 1)])
        #expect(flow.problems.count == 2)
    }

    @Test func readsEveryAction() throws {
        #expect(try step(#"{ "tap": "Add" }"#) == .tap(Target(any: "Add")))
        #expect(try step(#"{ "tap": { "x": 0.5, "y": 0.9 } }"#) == .tap(Target(x: 0.5, y: 0.9)))
        #expect(
            try step(#"{ "tap": { "id": "row", "offset": [-20, 45] } }"#) == .tap(Target(id: "row", offset: [-20, 45])))
        for wrong in [#"{ "id": "row", "offset": [4] }"#, #"{ "x": 0.5, "y": 0.5, "offset": [4, 4] }"#] {
            #expect(throws: DecodingError.self) { try step("{ \"tap\": \(wrong) }") }
        }
        #expect(try step(#"{ "press": { "id": "row" } }"#) == .press(Target(id: "row"), seconds: 1))
        #expect(try step(#"{ "type": "hello", "into": { "id": "name" } }"#) == .type("hello", into: Target(id: "name")))
        #expect(try step(#"{ "swipe": "up" }"#) == .swipe(.up, on: nil))
        #expect(try step(#"{ "scrollTo": "Terms" }"#) == .scrollTo(Target(any: "Terms"), .up))
        #expect(
            try step(#"{ "drag": "A", "to": "B" }"#)
                == .drag(from: Target(any: "A"), to: Target(any: "B"), seconds: 0.6))
        #expect(try step(#"{ "wait": "Done", "timeout": 30 }"#) == .wait(Target(any: "Done"), timeout: 30))
        #expect(try step(#"{ "hold": 1.5 }"#) == .hold(1.5))
    }

    @Test func survivesARoundTrip() throws {
        let steps: [Step] = [
            .tap(Target(label: "Add", kind: "button", index: 1)), .doubleTap(Target(any: "x")), .type("帳", into: nil),
            .swipe(.left, on: Target(id: "pages")), .waitGone(Target(contains: "Loading"), timeout: 5), .mark("payoff"),
            .shot("home"), .inspect("home"), .drag(from: Target(x: 0, y: 0), to: Target(x: 1, y: 1), seconds: 2),
        ]
        let flow = Flow(id: "a", bundleID: "b", launch: .init(arguments: ["-demo"]), steps: steps)
        #expect(try JSONDecoder().decode(Flow.self, from: JSONEncoder().encode(flow)) == flow)
    }

    @Test(arguments: [
        #"{ }"#, #"{ "tap": "A", "hold": 1 }"#, #"{ "tapp": "A" }"#, #"{ "tap": "A", "timeuot": 1 }"#,
        #"{ "tap": { "x": 0.5 } }"#, #"{ "tap": { "x": 300, "y": 20 } }"#, #"{ "tap": { } }"#,
        #"{ "swipe": "sideways" }"#,
    ])
    func refusesAMistake(_ json: String) {
        #expect(throws: DecodingError.self) { try step(json) }
    }

    @Test func findsProblemsBeforeLaunching() {
        let flow = Flow(
            id: "My Flow", bundleID: "", steps: [.shot("a"), .shot("a"), .mark("a"), .hold(90), .shot("b/c")])
        let problems = flow.problems
        #expect(problems.count == 5)
        #expect(problems.contains { $0.contains("used twice") })
    }

    @Test(arguments: ["examples/Crumb/AppStorePack/flows", ".github/e2e"])
    func theRepositorysFlowsCanRun(folder: String) throws {
        let root = URL(fileURLWithPath: #filePath).appending(path: "../../../../../../\(folder)").standardizedFileURL
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        #expect(!files.isEmpty)
        for file in files {
            let flow = try JSONDecoder().decode(Flow.self, from: Data(contentsOf: file))
            #expect(flow.problems.isEmpty, "\(file.lastPathComponent): \(flow.problems)")
        }
    }
}

@Suite struct EventLogTests {
    private func line(_ name: String, at time: Double) throws -> String {
        let event = FlowEvent(kind: "mark", name: name, time: time)
        return "some noise " + FlowEvent.prefix + String(decoding: try JSONEncoder().encode(event), as: UTF8.self)
    }

    @Test func momentsCountFromTheLaunch() throws {
        let log = EventLog()
        log.read(try line("a", at: 1002.5))
        log.read("Test Case started")
        log.read(try line("b", at: 1004.0004))
        #expect(log.events.map(\.name) == ["a", "b"])
        let noise = [
            FlowEvent(kind: "step", name: "1", time: 1001), FlowEvent(kind: "state", name: "launched", time: 1000),
        ]
        let moments = Take.moments(noise + log.events, from: 1000)
        #expect(moments.map(\.name) == ["a", "b"])
        #expect(moments.map(\.time) == [2.5, 4])
    }
}

@Suite struct RecordingTests {
    @Test func cutsOnTheAppAndFillsStillMoments() async throws {
        let scratch = try Scratch()
        let source = try scratch.file("source.mp4")
        let output = try scratch.file("recording.mov")
        // Ten frames a second stands in for a recording that skips what did not change.
        try await writeVideo(PixelSize(886, 1920), seconds: 4, fps: 10, to: source)
        let size = try await Recording.cut(source, from: 1.25, to: 5, into: output)
        #expect(size == PixelSize(886, 1920))
        let asset = AVURLAsset(url: output)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        #expect(abs(try await asset.load(.duration).seconds - 3.75) < 0.05)
        #expect(abs(try await track.load(.nominalFrameRate) - 30) < 0.1)
    }

    @Test func refusesAnEmptyRange() async throws {
        let scratch = try Scratch()
        let source = try scratch.file("source.mp4")
        try await writeVideo(PixelSize(320, 640), seconds: 1, fps: 10, to: source)
        await #expect(throws: PackError.self) {
            try await Recording.cut(source, from: 3, to: 2, into: scratch.file("out.mov"))
        }
    }

    @Test func asksTheDeviceToRecord() throws {
        let scratch = try Scratch()
        let file = try scratch.file("Runner.xctestrun")
        let plist: [String: Any] = [
            "FlowTests": ["TestBundlePath": "__TESTHOST__/x", "SystemAttachmentLifetime": "deleteOnSuccess"],
            "__xctestrun_metadata__": ["FormatVersion": 1],
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: file)
        let copy = try Runner.settings(from: file, records: true)
        #expect(copy.deletingLastPathComponent().path == file.deletingLastPathComponent().path)
        let read = try PropertyListSerialization.propertyList(from: Data(contentsOf: copy), format: nil)
        let target = (read as? [String: [String: Any]])?["FlowTests"]
        #expect(target?["PreferredScreenCaptureFormat"] as? String == "screenRecording")
        #expect(target?["SystemAttachmentLifetime"] as? String == "keepAlways")
    }
}

@Suite struct ShellTests {
    @Test func endsAProgramThatGoesQuiet() throws {
        let begin = Date()
        let output = try Shell.run("/bin/sh", ["-c", "echo started; exec sleep 60"], silence: 1)
        #expect(output.stalled)
        #expect(output.text == "started\n")
        #expect(-begin.timeIntervalSinceNow < 20)
    }

    @Test func leavesATalkativeProgramAlone() throws {
        let output = try Shell.run("/bin/sh", ["-c", "for i in 1 2 3 4; do echo $i; sleep 0.6; done"], silence: 2)
        #expect(!output.stalled)
        #expect(output.status == 0)
    }
}

@Suite struct DeviceTests {
    @Test func readsDevicectl() throws {
        let json = """
            { "result": { "devices": [
              { "hardwareProperties": { "udid": "W", "productType": "Watch7,14", "marketingName": "Apple Watch" },
                "deviceProperties": { "name": "Watch" }, "connectionProperties": { "transportType": "localNetwork" } },
              { "hardwareProperties": { "udid": "A", "productType": "iPhone18,3", "marketingName": "iPhone 17", "reality": "physical" },
                "deviceProperties": { "name": "Desk phone", "osVersionNumber": "27.2" }, "connectionProperties": { } },
              { "hardwareProperties": { "udid": "B", "productType": "iPad16,3", "marketingName": "iPad Pro", "reality": "physical" },
                "deviceProperties": { "name": "Studio pad", "osVersionNumber": "27.1" }, "connectionProperties": { "transportType": "wired" } }
            ] } }
            """
        let devices = try Devices.parsePhysical(Data(json.utf8))
        #expect(devices.map(\.udid) == ["B", "A"])
        #expect(devices[0].family == .ipad)
        #expect(try Devices.choose(nil, from: devices).udid == "B")
        #expect(try Devices.choose("iphone", from: devices).udid == "A")
        #expect(throws: PackError.self) { try Devices.choose("Pixel", from: devices) }
    }

    @Test func readsSimulators() throws {
        let json = """
            { "devices": {
              "com.apple.CoreSimulator.SimRuntime.iOS-27-1": [
                { "udid": "S", "name": "iPhone 17", "state": "Shutdown", "deviceTypeIdentifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-17" } ],
              "com.apple.CoreSimulator.SimRuntime.watchOS-27-0": [ { "udid": "X", "name": "Watch", "state": "Shutdown" } ] } }
            """
        let devices = try Devices.parseSimulators(Data(json.utf8))
        #expect(devices.map(\.udid) == ["S"])
        #expect(devices[0].system == "27.1")
        #expect(try Devices.chooseSimulator("iPhone 17", from: devices).udid == "S")
        #expect(try Devices.chooseSimulator(nil, from: devices).udid == "S")
    }

    @Test func picksTheNewestSystem() throws {
        let runtimes = ["26-2", "26-10", "26-1"].map {
            #""com.apple.CoreSimulator.SimRuntime.iOS-\#($0)": [{ "udid": "\#($0)", "name": "iPhone 17", "state": "Shutdown" }]"#
        }
        let json = #"{ "devices": { \#(runtimes.joined(separator: ", ")) } }"#
        let devices = try Devices.parseSimulators(Data(json.utf8))
        #expect(devices.map(\.system) == ["26.10", "26.2", "26.1"])
        #expect(try Devices.chooseSimulator("iPhone 17", from: devices).udid == "26-10")
    }

    @Test func saysWhereToGetASimulator() {
        for wanted in ["iPhone 17", nil] {
            let error = #expect(throws: PackError.self) { try Devices.chooseSimulator(wanted, from: []) }
            #expect(error?.localizedDescription.contains("Settings → Components") == true)
        }
    }
}

@Suite struct ResultTests {
    @Test func tellsALostConnectionFromAFailedFlow() {
        #expect(Runner.lostConnection(in: "FlowTests encountered an error (Lost connection to the application.)"))
        #expect(Runner.lostConnection(in: "The connection to “Desk phone” was interrupted."))
        #expect(!Runner.lostConnection(in: "FlowTests.swift:12: error: step 3: “Save” is not on screen"))
    }

    @Test func explainsARefusedAutomation() {
        let log = "FlowTests-Runner (1) encountered an error (Timed out while enabling automation mode.)"
        #expect(Runner.errors(in: log).contains("passcode"))
        #expect(Runner.errors(in: "noise\na.swift:1: error: bad\nnoise") == "a.swift:1: error: bad")
    }

    @Test func recoversAttachmentNames() throws {
        let json = """
            [ { "attachments": [
              { "exportedFileName": "E1.png", "suggestedHumanReadableName": "shot-home_0_6E1B0C5A-1111-4222-8333-444455556666.png" },
              { "exportedFileName": "E2.json", "suggestedHumanReadableName": "asp-events_0_6E1B0C5A-1111-4222-8333-444455556667.json" },
              { "exportedFileName": "E3.mp4", "suggestedHumanReadableName": "Screen Recording.mp4", "timestamp": 1000.5 } ] } ]
            """
        let files = try Attachment.parse(manifest: Data(json.utf8))
        #expect(files.map(\.name) == ["shot-home.png", "asp-events.json", "Screen Recording.mp4"])
        #expect(files.map(\.isVideo) == [false, false, true])
        #expect(files[2].time == 1000.5)
    }
}
