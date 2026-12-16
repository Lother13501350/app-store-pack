import Foundation
import Testing

@testable import PackKit

@Suite struct EditTests {
    private func edit(_ json: String) throws -> Edit { try JSONDecoder().decode(Edit.self, from: Data(json.utf8)) }

    private func take(_ marks: [String: Double]) throws -> Take {
        let moments = marks.map { #"{"kind":"mark","name":"\#($0.key)","time":\#($0.value)}"# }.joined(separator: ",")
        let json = """
            {"flow":"lunch","device":{"kind":"simulator","family":"iphone","model":"iPhone"},"recordedAt":0,
             "shots":[],"moments":[\(moments)]}
            """
        return try JSONDecoder().decode(Take.self, from: Data(json.utf8))
    }

    @Test func momentsAreMarksWithSecondsAdded() throws {
        let take = try take(["printed": 4, "print-2": 7])
        #expect(try take.time(of: "printed", length: 10) == 4)
        #expect(try take.time(of: "printed+0.5", length: 10) == 4.5)
        #expect(try take.time(of: "printed-1", length: 10) == 3)
        // A mark that looks like a sum is still a mark.
        #expect(try take.time(of: "print-2", length: 10) == 7)
        #expect(try take.time(of: "print-2+1", length: 10) == 8)
        #expect(try take.time(of: "end-2", length: 10) == 8)
        #expect(try take.time(of: "2.5", length: 10) == 2.5)
        for odd in ["inf", "nan", "1e30", "99999999999999999999", "-1"] {
            #expect(throws: PackError.self) { try take.time(of: odd, length: 10) }
        }
        #expect(throws: PackError("lunch has no moment \"paid\"; it has \(marks(take)), start, end")) {
            try take.time(of: "paid", length: 10)
        }
    }

    @Test func aChangeIsLookedForAfterItsMark() throws {
        let take = try take(["tapped": 4, "tap-2": 7])
        func time(_ moment: String) throws -> Double {
            try take.time(of: moment, length: 10) { $0 < 8 ? $0 + 1 : nil }
        }
        #expect(try time("change after tapped") == 5)
        #expect(try time("change after tapped+0.5") == 5.5)
        #expect(try time("change after tap-2") == 8)
        #expect(try time("tapped+0.5") == 4.5)
        #expect(throws: PackError("the screen doesn't change after \"end\" in lunch")) { try time("change after end") }
    }

    private func marks(_ take: Take) -> String { take.moments.map(\.name).joined(separator: ", ") }

    @Test func aMisspeltOrImpossibleClipIsRefused() {
        for clip in [#""form": "start""#, #""speed": 0"#, #""zoom": [1, 0.5]"#, #""focus": [2, 0]"#] {
            #expect(throws: DecodingError.self) { try edit(#"{"clips":[{"take":"lunch",\#(clip)}]}"#) }
        }
        #expect(throws: DecodingError.self) { try edit(#"{"clips":[]}"#) }
        #expect(throws: DecodingError.self) { try edit(#"{"clips":[{"take":"../lunch"}]}"#) }
    }

    @Test func longPausesAreShortenedAndMovementIsKept() throws {
        let clip = try edit(#"{"clips":[{"take":"lunch","pause":0.2}]}"#).clips[0]
        let moved = [true, true] + [Bool](repeating: false, count: 8) + [true, false, true]
        let frames = Timeline.played(100..<113, moved: moved, clip: clip, rate: 10)
        #expect(frames == [100, 101, 102, 103, 110, 111, 112])
    }

    @Test func speedAndHoldSetTheLength() throws {
        let clip = try edit(#"{"clips":[{"take":"lunch","speed":2,"hold":0.3}]}"#).clips[0]
        let frames = Timeline.played(0..<10, moved: [Bool](repeating: true, count: 10), clip: clip, rate: 10)
        #expect(frames == [0, 2, 4, 6, 8, 9, 9, 9])
        let slow = try edit(#"{"clips":[{"take":"lunch","speed":0.5}]}"#).clips[0]
        #expect(Timeline.played(0..<2, moved: [true, true], clip: slow, rate: 10) == [0, 0, 1, 1])
    }

    @Test func clipsOverlapWhileTheyDissolveAndShareACaption() throws {
        let clips = try edit(
            """
            {"clips":[{"take":"a","caption":"one"},{"take":"a","caption":"one","dissolve":0.2},{"take":"b"},
                      {"take":"b","caption":"one"}]}
            """
        ).clips
        let frames = [Array(0..<10), Array(20..<30), Array(0..<5), Array(5..<10)]
        let timeline = try Timeline(clips, ranges: [0..<10, 20..<30, 0..<5, 5..<10], frames: frames, rate: 10)
        #expect(timeline.placed.map(\.start) == [0, 8, 18, 23])
        #expect(timeline.length == 28)
        #expect(timeline.captions == [.init(name: "one", start: 0, end: 18), .init(name: "one", start: 23, end: 28)])
        #expect(timeline.frame(showing: 25, in: 1) == 13)
        #expect(timeline.frame(showing: 40, in: 1) == nil)
        #expect(throws: PackError.self) {
            try Timeline(
                clips, ranges: [0..<1, 1..<2, 2..<3, 3..<4], frames: [[0], [1], [2], [3]], rate: 10)
        }
    }

    @Test func aFrameThatWasLeftOutIsWhereTheNextOneIs() throws {
        let clips = try edit(#"{"clips":[{"take":"a"}]}"#).clips
        let timeline = try Timeline(clips, ranges: [0..<20], frames: [[0, 1, 2, 9, 10]], rate: 10)
        #expect(timeline.frame(showing: 5, in: 0) == 3)
        #expect(timeline.frame(showing: 15, in: 0) == 4)
        #expect(timeline.frame(showing: 20, in: 0) == nil)
    }
}
