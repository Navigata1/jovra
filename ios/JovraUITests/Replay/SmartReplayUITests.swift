import XCTest

/// T28 Smart replay on the demo match (Jon vs Alex, Sample): Point 42 from the fold, the one-tap winner correction
/// with its Recalculated toast, the "•••" sheet routes and captions, and the accessibility audit in light, dark and
/// AX5, portrait and landscape.
final class SmartReplayUITests: XCTestCase {
    static let demoSession = "b75c57d3-04df-5b4d-b969-32ed5cbfd97a"
    static let point42Label = "Point 42, 4–3, 30–15, Alex serving, 8 shots, Alex won, needs review"
    /// Session times from spec/fixtures/sample/jon-vs-alex.points.csv: Point 42 starts at 1,103,730 ms, Point 43 at
    /// 1,131,563 ms; the demo video is 54:00 (3,240,000 ms).
    static let point42StartMs = 1_103_730
    static let point43StartMs = 1_131_563
    static let durationMs = 3_240_000

    override func setUp() { continueAfterFailure = false }
    override func tearDown() async throws {
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
        try await super.tearDown()
    }

    @MainActor
    func testDemoPoint42ShowsTheFoldedScoreboardPointCardAndSpokenLabel() throws {
        let app = openDemoReplay(appearance: .light)
        goToPoint(42, in: app)
        XCTAssertEqual(app.staticTexts["replay.point.title"].label, "Point 42 · 8 shots")
        XCTAssertEqual(app.staticTexts["replay.point.detail"].label, "Set 1 · Game 8 · Alex serving · 4–3, 30–15")
        XCTAssertTrue(element("replay.point.needsReview", in: app).exists)
        XCTAssertEqual(element("replay.scoreboard", in: app).label, "Jon 4 games, 30. Alex 3 games, 15. Alex serving")
        let time = app.staticTexts["replay.time"].label
        XCTAssertTrue(time.hasPrefix("18:") && time.hasSuffix(" / 54:00"),
                      "the real playhead on the sample clock, just before Point 42's start at 18:23.7 (C15, D4): \(time)")
        XCTAssertEqual(timeline(app).value as? String, Self.point42Label)
        XCTAssertTrue(element("replay.sample", in: app).exists, "the sample video is badged")
        XCTAssertTrue(app.buttons["replay.outcome.A"].exists && app.buttons["replay.outcome.B"].exists)
        attachScreenshot(app, name: "s10-light-replay-point-42")
        try auditScreen(app, scrollIdentifier: "replay.scroll")
        revealReplayControl(app.staticTexts["replay.point.title"], in: app)
        attachScreenshot(app, name: "s10-light-point-card-detail")
    }

    @MainActor
    func testFlippingPoint42RecalculatesEveryLaterPointWithAToast() throws {
        let app = openDemoReplay(appearance: .light)
        goToPoint(42, in: app)
        let outcome = app.buttons["replay.outcome.A"]
        revealReplayControl(outcome, in: app)
        outcome.tap()
        let notice = app.descendants(matching: .any).matching(identifier: "toast").firstMatch
        let toast = notice.staticTexts.matching(NSPredicate(format: "label == %@", "Score updated for points 42–124")).firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 5), "the Recalculated toast lists the diff range")
        XCTAssertEqual(app.buttons["replay.outcome.A"].value as? String, "Selected")
        XCTAssertFalse(element("replay.point.needsReview", in: app).exists, "choosing the winner reviewed the point")
        attachScreenshot(app, name: "s10-light-recalculated")
        tapTimeline(beforeMs: Self.point43StartMs, in: app)
        XCTAssertTrue(waitForValue(timeline(app), prefix: "Point 43,"))
        XCTAssertEqual(element("replay.scoreboard", in: app).label, "Jon 4 games, 40. Alex 3 games, 15. Alex serving",
                       "Point 43 now starts at 40–15")
    }

    @MainActor
    func testMorePresentsCalibrationAndStringBrokeAtTheCurrentTimeAndTogglesPointCaptions() throws {
        let app = openDemoReplay(appearance: .light)
        goToPoint(42, in: app)
        app.buttons["replay.more"].tap()
        XCTAssertFalse(app.buttons["Captions (CC)"].exists, "the sample video has no caption track, so CC is hidden")
        app.buttons["Calibration"].tap()
        XCTAssertTrue(payload(in: app, contains: "At: 18:2"), "the calibration sheet opens at the playhead")
        XCTAssertTrue(payload(in: app, contains: "Session: \(Self.demoSession)"))
        app.buttons["sheet.close"].firstMatch.tap()
        app.buttons["replay.more"].tap()
        app.buttons["String broke"].tap()
        XCTAssertTrue(payload(in: app, contains: "At: 18:2"), "the string-broke sheet opens at the playhead")
        app.buttons["sheet.close"].firstMatch.tap()
        XCTAssertFalse(element("replay.pointCaption", in: app).exists)
        app.buttons["replay.more"].tap()
        app.buttons["Point captions"].tap()
        XCTAssertTrue(element("replay.pointCaption", in: app).waitForExistence(timeout: 5))
        XCTAssertEqual(element("replay.pointCaption", in: app).label, "Point 42 · 8 shots · Set 1 · Game 8 · Alex serving · 4–3, 30–15")
        app.buttons["replay.editPoint"].tap()
        XCTAssertTrue(payload(in: app, contains: "Point: 787834ed-9edc-5024-b62c-b36f790eac7e"),
                      "Edit point opens the point editor for Point 42")
    }

    @MainActor
    func testDarkPortraitReplayAccessibility() throws {
        let app = openDemoReplay(appearance: .dark)
        goToPoint(42, in: app)
        attachScreenshot(app, name: "s10-dark-replay-point-42")
        try auditScreen(app, scrollIdentifier: "replay.scroll")
    }

    @MainActor
    func testAX5PortraitReplayAccessibility() throws {
        let app = openDemoReplay(appearance: .light, contentSize: .accessibility5)
        goToPoint(42, in: app)
        revealReplayControl(app.staticTexts["replay.point.title"], in: app)
        attachScreenshot(app, name: "s10-ax5-replay-point-card")
        try auditScreen(app, scrollIdentifier: "replay.scroll")
    }

    @MainActor func testLightLandscapeReplayAccessibility() throws {
        try auditLandscape(appearance: .light, name: "s10-light-landscape-replay")
    }

    @MainActor func testDarkLandscapeReplayAccessibility() throws {
        try auditLandscape(appearance: .dark, name: "s10-dark-landscape-replay")
    }

    @MainActor func testAX5LandscapeReplayAccessibility() throws {
        try auditLandscape(appearance: .light, contentSize: .accessibility5, name: "s10-ax5-landscape-replay")
    }

    @MainActor
    private func auditLandscape(appearance: LaunchConfiguration.Appearance, contentSize: ContentSize? = nil, name: String) throws {
        let app = openDemoReplay(appearance: appearance, contentSize: contentSize)
        goToPoint(42, in: app)
        let enteredWide = app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height
        addTeardownBlock {
            await MainActor.run {
                XCUIDevice.shared.orientation = .portrait
                let activeApp = XCUIApplication()
                if activeApp.state != .runningForeground { activeApp.activate() }
                let originalShape = NSPredicate { _, _ in
                    let frame = activeApp.windows.firstMatch.frame
                    return (frame.width > frame.height) == enteredWide
                }
                XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: originalShape, object: nil)],
                                              timeout: 10), .completed, "Restore the original rendered window shape")
            }
        }
        rotateToLandscape(app)
        XCTAssertEqual(timeline(app).value as? String, Self.point42Label, "Landscape preserves the selected point")
        attachLandscapeScreenshot(name: name)
        try auditScreen(app, scrollIdentifier: "replay.scroll")
    }

    /// A paused video in a scroll view previously terminated Replay during frame analysis.
    @MainActor
    func testPausedFrameSurvivesScrollingAwayAndBack() throws {
        let app = openDemoReplay(appearance: .light)
        let scroll = app.scrollViews["replay.scroll"]
        let next = app.buttons["transport.nextFrame"]
        let previous = app.buttons["transport.previousFrame"]
        let readout = element("playback.readout", in: app)
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        let initial = try XCTUnwrap(readout.value as? String)
        next.tap()
        let changed = NSPredicate { _, _ in (readout.value as? String).map { $0 != initial } ?? false }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: changed, object: nil)], timeout: 10), .completed)
        let paused = try XCTUnwrap(readout.value as? String)
        let y = readout.frame.minY
        // Drag beside the point card. A swipe through the video or the jog strip controls that surface instead.
        let bottom = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.90))
        let top = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.35))
        bottom.press(forDuration: 0.05, thenDragTo: top)
        let moved = NSPredicate { _, _ in readout.frame.minY < y - 1 }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: moved, object: nil)], timeout: 5), .completed,
                       "The paused video surface actually scrolled")
        top.press(forDuration: 0.05, thenDragTo: bottom)
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertEqual(readout.value as? String, paused)
        previous.tap()
        let returned = NSPredicate { _, _ in readout.value as? String == initial }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: returned, object: nil)], timeout: 10), .completed)
    }

    // MARK: Helpers

    @MainActor
    private func openDemoReplay(appearance: LaunchConfiguration.Appearance, contentSize: ContentSize? = nil) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication.launchJovra(contentSize: contentSize) {
            $0.appearance = appearance; $0.profile = .fresh; $0.library = .fresh; $0.demo = .sample
        }
        let explore = app.buttons["welcome.exploreDemo"]
        XCTAssertTrue(explore.waitForExistence(timeout: 10))
        explore.tap()
        XCTAssertTrue(app.buttons["tab.sessions"].waitForExistence(timeout: 20))
        app.buttons["tab.sessions"].tap()
        let row = app.buttons["library.session.\(Self.demoSession)"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        openSavedSession(named: "Jon vs Alex", in: app)
        XCTAssertTrue(timeline(app).waitForExistence(timeout: 20))
        XCTAssertTrue(waitForValue(timeline(app), prefix: "Point 1,"), "the demo opens on Point 1")
        XCTAssertTrue(app.buttons["transport.playPause"].waitForExistence(timeout: 20), "the sample video opened")
        return app
    }

    /// Taps the event timeline a few seconds before Point 42 starts: between points the current point is the next
    /// one, so the card, scoreboard and spoken value show Point 42. (iOS UI tests cannot send VoiceOver's
    /// adjustable increment; the hosted ReplayCorrectionTests drive that one point at a time.)
    @MainActor
    private func goToPoint(_ number: Int, in app: XCUIApplication) {
        XCTAssertEqual(number, 42, "the fixture times below are Point 42's")
        tapTimeline(beforeMs: Self.point42StartMs, in: app)
        XCTAssertTrue(waitForValue(timeline(app), prefix: "Point 42,"), "the timeline moves to Point 42")
    }

    /// The timeline maps session time across its width inside a 10 pt inset (EventTimeline.currentSize / 2).
    @MainActor
    private func tapTimeline(beforeMs start: Int, in app: XCUIApplication) {
        let track = timeline(app)
        revealReplayControl(track, in: app)
        let width = track.frame.width
        let inset: CGFloat = 10
        let target = CGFloat(start - 3_000) / CGFloat(Self.durationMs)
        let x = inset + target * (width - 2 * inset)
        track.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: x, dy: 0)).tap()
    }

    @MainActor
    private func timeline(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "replay.timeline").firstMatch
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor
    private func waitForValue(_ element: XCUIElement, prefix: String, timeout: TimeInterval = 10) -> Bool {
        let predicate = NSPredicate { _, _ in (element.value as? String)?.hasPrefix(prefix) == true }
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: timeout) == .completed
    }

    /// iPhone landscape: the video leads and the panel (timeline, jog, transport, point card) trails.
    @MainActor
    private func rotateToLandscape(_ app: XCUIApplication) {
        XCUIDevice.shared.orientation = .landscapeLeft
        let window = app.windows.firstMatch
        let video = element("video.surface", in: app)
        let laidOut = NSPredicate { _, _ in
            window.frame.width > window.frame.height && self.timeline(app).exists && self.timeline(app).frame.minX > video.frame.maxX
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: laidOut, object: nil)], timeout: 10), .completed,
                       "Video must lead the controls: window \(window.frame), video \(video.frame), timeline \(self.timeline(app).frame)")
    }

    /// The screenshot API returns the portrait-oriented buffer in landscape; redraw it upright (as PlaybackCoreUITests).
    @MainActor
    private func attachLandscapeScreenshot(name: String) {
        let image = XCUIScreen.main.screenshot().image
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        let upright = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
        let attachment = XCTAttachment(image: upright)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The placeholder sheet's payload card (session, point, time) reads as one element.
    @MainActor
    private func payload(in app: XCUIApplication, contains text: String) -> Bool {
        let card = element("placeholder.payload", in: app)
        guard card.waitForExistence(timeout: 5) else { return false }
        let predicate = NSPredicate { _, _ in card.label.contains(text) }
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: 5) == .completed
    }

}
