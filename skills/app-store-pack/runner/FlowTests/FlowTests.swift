import XCTest

/// Performs a flow on whichever app it names. The app needs no changes and no test target of its own.
///
/// The flow arrives as base64 JSON in `ASP_FLOW` (`TEST_RUNNER_ASP_FLOW` on xcodebuild's side).
final class FlowTests: XCTestCase {
    private var app: XCUIApplication!
    private var events: [FlowEvent] = []
    private var alertButtons: [String] = []
    private var springboard: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    @MainActor
    func testFlow() throws {
        let environment = ProcessInfo.processInfo.environment
        let data = try XCTUnwrap(environment["ASP_FLOW"].flatMap { Data(base64Encoded: $0) }, "no flow was passed in")
        let flow = try JSONDecoder().decode(Flow.self, from: data)

        springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        app = XCUIApplication(bundleIdentifier: flow.bundleID)
        app.launchArguments = flow.launch?.arguments ?? []
        app.launchEnvironment = flow.launch?.environment ?? [:]
        if let language = environment["ASP_LANGUAGE"] {
            app.launchArguments += ["-AppleLanguages", "(\(language))"]
        }
        if let locale = environment["ASP_LOCALE"] {
            app.launchArguments += ["-AppleLocale", locale]
        }

        alertButtons = flow.alertButtons ?? []

        defer { attachEvents() }
        // Opened over another app, iOS would add a link back to that app to the status bar.
        XCUIDevice.shared.press(.home)
        // SpringBoard always counts as running, so there is nothing to wait for but the animation.
        Thread.sleep(forTimeInterval: 1.5)
        app.launch()
        report("state", "launched")
        // A video that floats before the first step is the person's own; one that comes later is the app's. Pushed off the
        // side, it still leaves a handle on the app.
        if springboard.windows["PIP-SBInteractionPassThroughView"].firstMatch.exists {
            stop("a picture in picture video is over the app. Close it on the device and run this again", 1)
        }
        for (number, step) in flow.steps.enumerated() {
            XCTContext.runActivity(named: "Step \(number + 1): \(step.kind)") { _ in
                report("step", "\(number + 1)")
                lookForInterruptions(number + 1)
                perform(step, number: number + 1)
            }
        }
        report("state", "finished")
    }

    /// Answers the alerts the flow expects, and stops at a notification: it is the person's own, and it would be in
    /// the recording. XCTest's own interruption handling doesn't watch over taps on coordinates.
    @MainActor
    private func lookForInterruptions(_ number: Int) {
        if !alertButtons.isEmpty {
            let alert = springboard.alerts.firstMatch
            if alert.exists, let label = alertButtons.first(where: { alert.buttons[$0].exists }) {
                alert.buttons[label].tap()
                _ = alert.waitForNonExistence(timeout: 3)
            }
        }
        if springboard.descendants(matching: .any)["NotificationShortLookView"].firstMatch.exists {
            stop("a notification covered the screen. Turn on Do Not Disturb on the device and run this again", number)
        }
    }

    @MainActor
    private func perform(_ step: Step, number: Int) {
        switch step {
        case .tap(let target): point(at: target, number).tap()
        case .doubleTap(let target): point(at: target, number).doubleTap()
        case .press(let target, let seconds): point(at: target, number).press(forDuration: seconds)
        case .type(let text, let field):
            if let field { point(at: field, number).tap() }
            for (index, letter) in text.enumerated() {
                // A banner stays for about five seconds, less than a long text takes.
                if index > 0, index % 10 == 0 { lookForInterruptions(number) }
                app.typeText(String(letter))
                Thread.sleep(forTimeInterval: 0.06)
            }
        case .swipe(let direction, let target): swipe(direction, on: target, number)
        case .scrollTo(let target, let direction):
            let element = find(target)
            var tries = 0
            while !(element.exists && element.isHittable), tries < 15 {
                swipe(direction, on: nil, number)
                tries += 1
            }
            if !(element.exists && element.isHittable) { stop("could not scroll to \(describe(target))", number) }
        case .drag(let from, let to, let seconds):
            let start = point(at: from, number)
            let end = point(at: to, number)
            let distance = hypot(end.screenPoint.x - start.screenPoint.x, end.screenPoint.y - start.screenPoint.y)
            start.press(
                forDuration: 0.1, thenDragTo: end, withVelocity: XCUIGestureVelocity(distance / max(seconds, 0.1)),
                thenHoldForDuration: 0.1)
        case .wait(let target, let timeout):
            if !waits(timeout, number, until: { find(target).waitForExistence(timeout: $0) }) {
                stop("\(describe(target)) did not appear in \(timeout) s", number)
            }
        case .waitGone(let target, let timeout):
            if !waits(timeout, number, until: { find(target).waitForNonExistence(timeout: $0) }) {
                stop("\(describe(target)) was still there after \(timeout) s", number)
            }
        case .hold(let seconds):
            let end = Date().addingTimeInterval(seconds)
            while end.timeIntervalSinceNow > 0 {
                Thread.sleep(forTimeInterval: min(1, end.timeIntervalSinceNow))
                lookForInterruptions(number)
            }
        case .mark(let name): report("mark", name)
        case .shot(let name):
            report("shot", name)
            keep(XCUIScreen.main.screenshot(), as: "shot-\(name).png")
        case .inspect(let name): inspect(name)
        }
    }

    /// Waits in short slices, so that an alert which holds up the app is answered while waiting.
    @MainActor
    private func waits(_ timeout: Double, _ number: Int, until done: (TimeInterval) -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while true {
            let left = end.timeIntervalSinceNow
            if done(max(0.1, min(1, left))) { return true }
            if left <= 1 { return false }
            lookForInterruptions(number)
        }
    }

    // MARK: - Finding things

    @MainActor
    private func find(_ target: Target) -> XCUIElement {
        let kind = target.kind.flatMap { Self.kinds[$0] } ?? .any
        var query = app.descendants(matching: kind)
        if let any = target.any {
            // An identifier is exact on purpose; a label may be what the person reads on screen.
            query = query.matching(NSPredicate(format: "identifier == %@ OR label == %@", any, any))
        }
        if let id = target.id { query = query.matching(NSPredicate(format: "identifier == %@", id)) }
        if let label = target.label { query = query.matching(NSPredicate(format: "label == %@", label)) }
        if let contains = target.contains {
            query = query.matching(NSPredicate(format: "label CONTAINS[cd] %@", contains))
        }
        return target.index.map { query.element(boundBy: $0) } ?? query.firstMatch
    }

    /// Where to touch: the middle of the element, or the given fraction of the screen.
    @MainActor
    private func point(at target: Target, _ number: Int) -> XCUICoordinate {
        if let x = target.x, let y = target.y {
            return app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        }
        let element = find(target)
        if !element.waitForExistence(timeout: 10) { stop("\(describe(target)) is not on screen", number) }
        let middle = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        guard let offset = target.offset else { return middle }
        return middle.withOffset(CGVector(dx: offset[0], dy: offset[1]))
    }

    @MainActor
    private func swipe(_ direction: Direction, on target: Target?, _ number: Int) {
        let element = target.map(find) ?? app!
        if target != nil, !element.waitForExistence(timeout: 10) {
            stop("\(describe(target!)) is not on screen", number)
        }
        switch direction {
        case .up: element.swipeUp()
        case .down: element.swipeDown()
        case .left: element.swipeLeft()
        case .right: element.swipeRight()
        }
    }

    private func describe(_ target: Target) -> String {
        if let x = target.x, let y = target.y { return "the point \(x), \(y)" }
        let parts = [
            target.any, target.id.map { "id \($0)" }, target.label, target.contains.map { "…\($0)…" }, target.kind,
        ]
        return "“" + parts.compactMap { $0 }.joined(separator: ", ") + "”"
    }

    private static let kinds: [String: XCUIElement.ElementType] = [
        "button": .button, "cell": .cell, "image": .image, "link": .link, "menuItem": .menuItem,
        "navigationBar": .navigationBar,
        "other": .other, "picker": .picker, "scrollView": .scrollView, "searchField": .searchField,
        "secureTextField": .secureTextField,
        "segmentedControl": .segmentedControl, "slider": .slider, "staticText": .staticText, "stepper": .stepper,
        "switch": .switch,
        "tabBar": .tabBar, "table": .table, "textField": .textField, "textView": .textView, "toggle": .toggle,
        "webView": .webView,
    ]

    // MARK: - Reporting

    private func report(_ kind: String, _ name: String) {
        let event = FlowEvent(kind: kind, name: name, time: Date().timeIntervalSince1970)
        events.append(event)
        if let data = try? JSONEncoder().encode(event) {
            print(FlowEvent.prefix + String(decoding: data, as: UTF8.self))
            fflush(stdout)
        }
    }

    /// Ends the flow with what was on screen, so the next attempt can be written from it.
    @MainActor
    private func stop(_ reason: String, _ number: Int) {
        report("failed", "step \(number): \(reason)")
        inspect("failure")
        XCTFail("step \(number): \(reason)")
    }

    @MainActor
    private func inspect(_ name: String) {
        keep(XCUIScreen.main.screenshot(), as: "inspect-\(name).png")
        keep(XCTAttachment(string: app.debugDescription), as: "inspect-\(name).txt")
    }

    @MainActor
    private func keep(_ screenshot: XCUIScreenshot, as name: String) {
        keep(XCTAttachment(data: screenshot.pngRepresentation, uniformTypeIdentifier: "public.png"), as: name)
    }

    private func keep(_ attachment: XCTAttachment, as name: String) {
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func attachEvents() {
        guard let data = try? JSONEncoder().encode(events) else { return }
        keep(XCTAttachment(data: data, uniformTypeIdentifier: "public.json"), as: FlowEvent.attachment)
    }
}
