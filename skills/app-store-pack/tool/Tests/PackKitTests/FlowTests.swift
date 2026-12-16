import Foundation
import Testing

@testable import PackKit

@Suite struct FlowTests {
    private func step(_ json: String) throws -> Step { try JSONDecoder().decode(Step.self, from: Data(json.utf8)) }

    @Test func readsEveryAction() throws {
        #expect(try step(#"{ "tap": "Add" }"#) == .tap(Target(any: "Add")))
        #expect(try step(#"{ "tap": { "x": 0.5, "y": 0.9 } }"#) == .tap(Target(x: 0.5, y: 0.9)))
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

    @Test func theExampleFlowsAreValid() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appending(path: "../../../../../examples/Crumb/AppStorePack/flows").standardizedFileURL
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        #expect(!files.isEmpty)
        for file in files {
            #expect(try JSONDecoder().decode(Flow.self, from: Data(contentsOf: file)).problems.isEmpty)
        }
    }
}

@Suite struct EventLogTests {
    private func line(_ name: String, at time: Double) throws -> String {
        let event = FlowEvent(kind: "mark", name: name, time: time)
        return "some noise " + FlowEvent.prefix + String(decoding: try JSONEncoder().encode(event), as: UTF8.self)
    }

    @Test func theSmallestDelayGivesTheClockOffset() throws {
        let log = EventLog()
        // The device's clock is 100 s ahead; lines take 0.30, 0.05 and 0.40 s to arrive.
        log.read(try line("a", at: 1100), arrival: 1000.30)
        log.read(try line("b", at: 1101), arrival: 1001.05)
        log.read(try line("c", at: 1102), arrival: 1002.40)
        log.read("Test Case started", arrival: 1003)
        #expect(abs(log.clockOffset - -99.95) < 0.001)
        let moments = EventLog.moments(log.events, offset: log.clockOffset, start: 999)
        #expect(moments.map(\.name) == ["a", "b", "c"])
        #expect(abs(moments[1].time - 2.05) < 0.002)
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
    }
}

@Suite struct RecorderTests {
    let phone = Device(
        kind: .device, udid: "A", name: "Desk phone", model: "iPhone 17", family: .iphone, system: nil, connection: .usb
    )

    @Test func readsTheRecordersLog() {
        let started = ScreenRecorder.parseStart("START 1790000000.250 1206x2622")
        #expect(started == .init(time: 1_790_000_000.25, size: PixelSize(1206, 2622)))
        #expect(ScreenRecorder.parseStart("SECOND 1 60") == nil)
        #expect(ScreenRecorder.problem("DENIED", device: phone)?.contains("Camera") == true)
        #expect(ScreenRecorder.problem("SECOND 1 60", device: phone) == nil)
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
              { "exportedFileName": "E2.json", "suggestedHumanReadableName": "asp-events_0_6E1B0C5A-1111-4222-8333-444455556667.json" } ] } ]
            """
        let files = try Attachments.parse(manifest: Data(json.utf8))
        #expect(files == ["shot-home.png": "E1.png", "asp-events.json": "E2.json"])
    }
}
