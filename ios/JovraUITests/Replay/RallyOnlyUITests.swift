import XCTest

/// T33 Rally-only playback (N7) on the demo match (Jon vs Alex, Sample): the transport's fifth disc, the skipped-time
/// chips, playing one stretch once, the way back to all footage, a 4 s post-roll saved in the session, the disabled
/// state on a session with nothing to cut around, and the accessibility audit in light, dark and AX5, portrait and
/// landscape. Demo numbers come from spec/fixtures/sample/jon-vs-alex.session.json with the default 1.5 s / 2.5 s
/// rolls: 124 points keep 22:51.7 of 54:00, and the first skipped stretch is 5,514–14,890 ms ("+0:09").
final class RallyOnlyUITests: XCTestCase {
    static let demoSession = "b75c57d3-04df-5b4d-b969-32ed5cbfd97a"
    static let firstSkipped = "rallyOnly.chip.5514-14890"
    /// Point 1's first event id: its clip's target.
    static let firstPoint = "3a24700f-0a33-528d-8bf6-851e1b3e23b7"

    override func setUp() { continueAfterFailure = false }
    override func tearDown() async throws {
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
        try await super.tearDown()
    }

    // MARK: Journeys

    @MainActor
    func testRallyOnlyShowsSkippedChipsPlaysOneOnceAndReturnsToAllFootage() throws {
        let app = openDemoReplay(appearance: .light)
        let toggle = rallyOnlyToggle(in: app)
        XCTAssertEqual(toggle.label, "Rally only")
        XCTAssertTrue(wait(for: toggle, value: "Off"))
        XCTAssertFalse(chips(in: app).firstMatch.exists, "no chips while all footage plays")

        toggle.tap()
        XCTAssertTrue(wait(for: toggle, value: "On, 22 minutes of 54"))
        XCTAssertGreaterThan(chips(in: app).count, 0, "skipped stretches show chips")
        let caption = element("rallyOnly.caption", in: app)
        revealReplayControl(caption, in: app)
        XCTAssertEqual(caption.label, "Rally only, 22 minutes of 54")
        XCTAssertEqual(element("rallyOnly.source", in: app).label, "From your marks")
        attachScreenshot(app, name: "s10-light-rally-only-on")

        // The chip for the first skipped stretch plays it once from its start.
        let chip = app.buttons[Self.firstSkipped]
        revealReplayControl(chip, in: app)
        XCTAssertEqual(chip.label, "Skipped 9 seconds, show")
        chip.tap()
        XCTAssertTrue(wait(for: chip, label: "Showing 9 seconds"), "got \(chip.label)")
        XCTAssertTrue(app.staticTexts["replay.time"].label.hasPrefix("0:0") || app.staticTexts["replay.time"].label.hasPrefix("0:1"),
                      "the playhead is in the stretch: \(app.staticTexts["replay.time"].label)")
        attachScreenshot(app, name: "s10-light-rally-only-showing")
        app.buttons["transport.playPause"].tap()

        // "Show all footage" is one tap away; the toggle turns it back on and off again.
        let showAll = app.buttons["rallyOnly.showAll"]
        revealReplayControl(showAll, in: app)
        showAll.tap()
        XCTAssertTrue(wait(for: toggle, value: "Off"))
        XCTAssertFalse(chips(in: app).firstMatch.exists)
        XCTAssertFalse(element("rallyOnly.card", in: app).exists)
        revealReplayControl(toggle, in: app)
        toggle.tap()
        XCTAssertTrue(wait(for: toggle, value: "On, 22 minutes of 54"))
        toggle.tap()
        XCTAssertTrue(wait(for: toggle, value: "Off"), "the toggle returns to the full video")
        XCTAssertFalse(chips(in: app).firstMatch.exists)
    }

    @MainActor
    func testAFourSecondPostRollIsSavedInTheSession() throws {
        let app = openDemoReplay(appearance: .light, library: .relaunchable)
        let toggle = rallyOnlyToggle(in: app)
        toggle.tap()
        XCTAssertTrue(wait(for: toggle, value: "On, 22 minutes of 54"))
        let clips = app.buttons["rallyOnly.clips"]
        revealReplayControl(clips, in: app)
        clips.tap()

        let longer = app.buttons["rallyOnly.postRoll.longer"]
        XCTAssertTrue(longer.waitForExistence(timeout: 10))
        let value = app.staticTexts["rallyOnly.postRoll.value"]
        XCTAssertEqual(value.label, "2.5s")
        for expected in ["3.0s", "3.5s", "4.0s"] {
            longer.tap()
            XCTAssertTrue(wait(for: value, label: expected), "got \(value.label)")
        }
        XCTAssertEqual(app.staticTexts["rallyOnly.preRoll.value"].label, "1.5s")
        attachScreenshot(app, name: "s10-light-rally-only-clips")

        // Saved in the session document, not only on screen.
        let library = try AppFiles.library(folder: "JOVRA-relaunchable")
        let file = library.appendingPathComponent("sessions/\(Self.demoSession)/session.json")
        let document = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let rolls = try XCTUnwrap(document["rallyPlayback"] as? [String: Any])
        XCTAssertEqual(rolls["postRollMs"] as? Int, 4_000)
        XCTAssertEqual(rolls["preRollMs"] as? Int, 1_500)

        app.buttons["rallyOnly.done"].tap()
        XCTAssertTrue(wait(for: toggle, value: "On, 25 minutes of 54"), "4 s after each point keeps 25:56 of 54:00")

        // A new Replay reads the saved post-roll back.
        app.buttons["replay.close"].tap()
        openSavedSession(named: "Jon vs Alex", in: app)
        let reopened = rallyOnlyToggle(in: app)
        XCTAssertTrue(reopened.waitForExistence(timeout: 20))
        XCTAssertTrue(wait(for: reopened, value: "Off"), "a reopened Replay starts on all footage")
        reopened.tap()
        XCTAssertTrue(wait(for: reopened, value: "On, 25 minutes of 54"))
    }

    /// Story 195's per-clip half: one point's own post-roll, saved for that clip only.
    @MainActor
    func testOnePointCanHaveItsOwnPostRoll() throws {
        let app = openDemoReplay(appearance: .light, library: .relaunchable)
        let toggle = rallyOnlyToggle(in: app)
        toggle.tap()
        XCTAssertTrue(wait(for: toggle, value: "On, 22 minutes of 54"))
        openClips(in: app)

        let clip = "rallyOnly.clip.\(Self.firstPoint)"
        let timing = app.buttons["\(clip).timing"]
        revealInSheet(timing, in: app)
        XCTAssertEqual(timing.label, "Timing for point 1")
        timing.tap()
        let longer = app.buttons["\(clip).postRoll.longer"]
        revealInSheet(longer, in: app)
        XCTAssertEqual(longer.label, "After point 1, longer")
        let value = app.staticTexts["\(clip).postRoll.value"]
        XCTAssertEqual(value.label, "2.5s", "a clip starts from the session's rolls")
        for expected in ["3.0s", "3.5s"] {
            longer.tap()
            XCTAssertTrue(wait(for: value, label: expected), "got \(value.label)")
        }
        XCTAssertEqual(app.staticTexts["\(clip).preRoll.value"].label, "1.5s")
        XCTAssertEqual(app.staticTexts["rallyOnly.postRoll.value"].label, "2.5s", "the session's post-roll is unchanged")
        attachScreenshot(app, name: "s10-light-rally-only-clip-timing")

        // Saved in the session document for that clip only.
        let library = try AppFiles.library(folder: "JOVRA-relaunchable")
        let file = library.appendingPathComponent("sessions/\(Self.demoSession)/session.json")
        let document = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let playback = try XCTUnwrap(document["rallyPlayback"] as? [String: Any])
        XCTAssertEqual(playback["postRollMs"] as? Int, 2_500)
        let clips = try XCTUnwrap(playback["clips"] as? [[String: Any]])
        XCTAssertEqual(clips.count, 1)
        XCTAssertEqual(clips.first?["targetId"] as? String, Self.firstPoint)
        XCTAssertEqual(clips.first?["postRollMs"] as? Int, 3_500)
        XCTAssertNil(clips.first?["preRollMs"], "the side left alone keeps following the session")
    }

    @MainActor
    func testASessionWithNothingToCutAroundExplainsTheDisabledToggle() throws {
        let app = try openImportedReplay()
        let toggle = rallyOnlyToggle(in: app)
        XCTAssertTrue(toggle.waitForExistence(timeout: 20))
        XCTAssertTrue(wait(for: toggle, value: "Unavailable"))
        let note = element("rallyOnly.unavailableNote", in: app)
        revealReplayControl(note, in: app)
        XCTAssertEqual(note.label, "Mark points to watch rallies only")
        attachScreenshot(app, name: "s10-light-rally-only-unavailable")
        revealReplayControl(toggle, in: app)
        toggle.tap()
        let explanation = element("rallyOnly.unavailable", in: app)
        XCTAssertTrue(explanation.waitForExistence(timeout: 5))
        XCTAssertEqual(explanation.label, "Mark points to watch rallies only")
        XCTAssertTrue(wait(for: toggle, value: "Unavailable"), "tapping explains; it does not turn anything on")
        XCTAssertFalse(chips(in: app).firstMatch.exists)
    }

    // MARK: Accessibility

    @MainActor func testLightPortraitAccessibility() throws {
        let app = openWithRallyOnly(appearance: .light)
        try auditScreen(app, scrollIdentifier: "replay.scroll")
    }

    @MainActor func testDarkPortraitAccessibilityWithTheClipsSheet() throws {
        let app = openWithRallyOnly(appearance: .dark)
        attachScreenshot(app, name: "s10-dark-rally-only-on")
        try auditScreen(app, scrollIdentifier: "replay.scroll")
        openClips(in: app)
        openFirstClipTiming(in: app)
        attachScreenshot(app, name: "s10-dark-rally-only-clips")
        try auditSheet(app)
    }

    @MainActor func testAX5PortraitAccessibilityWithTheClipsSheet() throws {
        let app = openWithRallyOnly(appearance: .light, contentSize: .accessibility5)
        let toggle = rallyOnlyToggle(in: app)
        revealReplayControl(toggle, in: app)
        XCTAssertGreaterThanOrEqual(toggle.frame.width.rounded(), 44)
        XCTAssertGreaterThanOrEqual(toggle.frame.height.rounded(), 44)
        for chip in chips(in: app).allElementsBoundByIndex where chip.isHittable {
            XCTAssertGreaterThanOrEqual(chip.frame.height.rounded(), 44, chip.identifier)
            XCTAssertGreaterThanOrEqual(chip.frame.width.rounded(), 44, chip.identifier)
        }
        // The audit runs at the rally-only card, as SmartReplay's AX5 audit runs at the point card: the frame
        // readout and axis above it belong to the timeline, which this ticket does not change.
        revealReplayControl(element("rallyOnly.clips", in: app), in: app)
        attachScreenshot(app, name: "s10-ax5-rally-only-on")
        try auditScreen(app, scrollIdentifier: "replay.scroll")
        openClips(in: app)
        openFirstClipTiming(in: app)
        let timing = app.buttons["rallyOnly.clip.\(Self.firstPoint).timing"]
        XCTAssertGreaterThanOrEqual(timing.frame.width.rounded(), 44)
        XCTAssertGreaterThanOrEqual(timing.frame.height.rounded(), 44)
        attachScreenshot(app, name: "s10-ax5-rally-only-clips")
        try auditSheet(app)
    }

    @MainActor func testLightLandscapeAccessibility() throws {
        try auditLandscape(appearance: .light, name: "s10-light-landscape-rally-only")
    }

    @MainActor func testDarkLandscapeAccessibility() throws {
        try auditLandscape(appearance: .dark, name: "s10-dark-landscape-rally-only")
    }

    @MainActor func testAX5LandscapeAccessibility() throws {
        try auditLandscape(appearance: .light, contentSize: .accessibility5, name: "s10-ax5-landscape-rally-only")
    }

    // MARK: Helpers

    @MainActor
    private func auditLandscape(appearance: LaunchConfiguration.Appearance, contentSize: ContentSize? = nil, name: String) throws {
        // From Point 42, as SmartReplayUITests' landscape audits. At the demo's first point XCTest's audit of this
        // landscape panel does not finish (-56) with rally-only playback on or off; from Point 42 it does.
        let app = openDemoReplay(appearance: appearance, contentSize: contentSize)
        goToPoint42(in: app)
        let onToggle = rallyOnlyToggle(in: app)
        revealReplayControl(onToggle, in: app)
        onToggle.tap()
        XCTAssertTrue(wait(for: onToggle, value: "On, 22 minutes of 54"))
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
        XCUIDevice.shared.orientation = .landscapeLeft
        let window = app.windows.firstMatch
        let wide = NSPredicate { _, _ in window.frame.width > window.frame.height }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: wide, object: nil)], timeout: 10), .completed)
        let toggle = rallyOnlyToggle(in: app)
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        XCTAssertTrue(wait(for: toggle, value: "On, 22 minutes of 54"), "landscape keeps rally-only playback on")
        revealReplayControl(toggle, in: app)
        attachLandscapeScreenshot(name: name)
        try auditScreen(app, scrollIdentifier: "replay.scroll")
    }

    @MainActor
    private func openWithRallyOnly(appearance: LaunchConfiguration.Appearance, contentSize: ContentSize? = nil) -> XCUIApplication {
        let app = openDemoReplay(appearance: appearance, contentSize: contentSize)
        let toggle = rallyOnlyToggle(in: app)
        revealReplayControl(toggle, in: app)
        toggle.tap()
        XCTAssertTrue(wait(for: toggle, value: "On, 22 minutes of 54"))
        return app
    }

    @MainActor
    private func openClips(in app: XCUIApplication) {
        let clips = app.buttons["rallyOnly.clips"]
        revealReplayControl(clips, in: app)
        clips.tap()
        XCTAssertTrue(app.buttons["rallyOnly.postRoll.longer"].waitForExistence(timeout: 10))
    }

    /// Opens point 1's own timing, so the sheet's audit covers a clip's timing rows.
    @MainActor
    private func openFirstClipTiming(in app: XCUIApplication) {
        let timing = app.buttons["rallyOnly.clip.\(Self.firstPoint).timing"]
        revealInSheet(timing, in: app)
        timing.tap()
        let longer = app.buttons["rallyOnly.clip.\(Self.firstPoint).postRoll.longer"]
        XCTAssertTrue(longer.waitForExistence(timeout: 5))
        let sheetScroll = app.scrollViews["rallyOnly.sheetScroll"]
        for _ in 0..<4 where !app.staticTexts["rallyOnly.sheetTop"].isHittable { sheetScroll.swipeDown(velocity: .slow) }
    }

    @MainActor
    private func openDemoReplay(appearance: LaunchConfiguration.Appearance, contentSize: ContentSize? = nil,
                                library: LaunchConfiguration.Library = .fresh) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication.launchJovra(contentSize: contentSize) {
            $0.appearance = appearance; $0.profile = .fresh; $0.library = library; $0.demo = .sample
        }
        let explore = app.buttons["welcome.exploreDemo"]
        XCTAssertTrue(explore.waitForExistence(timeout: 10))
        explore.tap()
        XCTAssertTrue(app.buttons["tab.sessions"].waitForExistence(timeout: 20))
        app.buttons["tab.sessions"].tap()
        XCTAssertTrue(app.buttons["library.session.\(Self.demoSession)"].waitForExistence(timeout: 10))
        openSavedSession(named: "Jon vs Alex", in: app)
        XCTAssertTrue(app.buttons["transport.playPause"].waitForExistence(timeout: 20), "the sample video opened")
        XCTAssertTrue(rallyOnlyToggle(in: app).waitForExistence(timeout: 20))
        return app
    }

    /// A synthetic recording imported with no points or marks.
    @MainActor
    private func openImportedReplay() throws -> XCUIApplication {
        let video = try Self.syntheticVideo().path
        let app = XCUIApplication.launchJovra {
            $0.demo = .off
            $0.appearance = .light
            $0.library = .fresh
            $0.importSelection = [video]
        }
        app.buttons["tab.sessions"].tap()
        XCTAssertTrue(app.buttons["library.import"].waitForExistence(timeout: 10))
        app.buttons["library.import"].tap()
        let files = app.buttons["import.source.files"]
        XCTAssertTrue(files.waitForExistence(timeout: 10))
        reveal(files, in: app)
        files.tap()
        let name = app.textFields["import.player"]
        reveal(name, in: app)
        name.tap(); name.typeText("Sample Player\n")
        let choose = app.buttons["import.choose"]
        reveal(choose, in: app)
        choose.tap()
        let view = app.buttons["processing.viewSession"]
        XCTAssertTrue(view.waitForExistence(timeout: 30))
        reveal(view, in: app)
        view.tap()
        XCTAssertTrue(app.buttons["playback.readout"].waitForExistence(timeout: 20))
        return app
    }

    /// Taps the timeline just before Point 42 (the fixture times are SmartReplayUITests'), as its landscape audits do.
    /// The timeline maps session time across its width inside a 10 pt inset.
    @MainActor
    private func goToPoint42(in app: XCUIApplication) {
        let track = app.descendants(matching: .any).matching(identifier: "replay.timeline").firstMatch
        revealReplayControl(track, in: app)
        let inset: CGFloat = 10
        let target = CGFloat(SmartReplayUITests.point42StartMs - 3_000) / CGFloat(SmartReplayUITests.durationMs)
        track.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            .withOffset(CGVector(dx: inset + target * (track.frame.width - 2 * inset), dy: 0)).tap()
        let atPoint42 = NSPredicate { _, _ in (track.value as? String)?.hasPrefix("Point 42,") == true }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: atPoint42, object: nil)], timeout: 10),
                       .completed, "the timeline moves to Point 42")
    }

    /// Scrolls the clips sheet until `element` is on screen.
    @MainActor
    private func revealInSheet(_ element: XCUIElement, in app: XCUIApplication) {
        let scroll = app.scrollViews["rallyOnly.sheetScroll"]
        for _ in 0..<8 where !(element.exists && element.isHittable) { scroll.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.isHittable, "Cannot reach \(element.identifier) in the clips sheet")
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        let scroll = app.scrollViews.firstMatch
        for _ in 0..<8 where !(element.exists && element.isHittable) { scroll.swipeUp() }
        for _ in 0..<8 where !(element.exists && element.isHittable) { scroll.swipeDown() }
    }

    private static func syntheticVideo() throws -> URL {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let media = repository.appendingPathComponent(".cache/media")
        let folder = try FileManager.default.contentsOfDirectory(atPath: media.path).first { $0.hasPrefix("fixtureCamera-") }
        guard let folder else { throw XCTSkip("Render the sample video first: python3 scripts/media/render.py --set fixtureCamera") }
        return media.appendingPathComponent(folder).appendingPathComponent("fixture-camera-720p30.mp4")
    }

    /// The toggle trait makes the disc a switch to XCUITest, not a button.
    @MainActor
    private func rallyOnlyToggle(in app: XCUIApplication) -> XCUIElement { element("transport.rallyOnly", in: app) }

    @MainActor
    private func chips(in app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'rallyOnly.chip.'"))
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor
    private func wait(for element: XCUIElement, value: String, timeout: TimeInterval = 10) -> Bool {
        let predicate = NSPredicate { _, _ in element.value as? String == value }
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: timeout) == .completed
    }

    @MainActor
    private func wait(for element: XCUIElement, label: String, timeout: TimeInterval = 10) -> Bool {
        let predicate = NSPredicate { _, _ in element.exists && element.label == label }
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: timeout) == .completed
    }

    /// The screenshot API returns the portrait-oriented buffer in landscape; redraw it upright (as SmartReplayUITests).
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
}
