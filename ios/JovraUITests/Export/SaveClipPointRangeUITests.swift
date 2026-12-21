import XCTest

/// W2-08: a point card's Save clip opens the clip sheet on that point, widened by 1.5 s before and 2.5 s after,
/// shows the times as m:ss with tenths, and moves them in half-second nudges. Light, dark and AX5, each audited.
/// The frames themselves are checked in the hosted SaveClipPointRangeTests on the frame-counter fixture.
final class SaveClipPointRangeUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    func testLightSaveClipOpensOnThePointsPaddedRangeAndNudgesByHalfASecond() throws {
        let app = openSaveClipFromPoint(appearance: .light)
        assertPointRange(in: app)
        attachScreenshot(app, name: "w2-08-light-point-range")
        try auditScreen(app, scrollIdentifier: "export.scroll")

        // The plus beside the start time moves it half a second later; the minus beside the end, earlier.
        let start = element("export.from", in: app), end = element("export.to", in: app)
        revealReplayControl(start, in: app)
        start.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        XCTAssertTrue(waitForValue(start, "2.0 seconds"), String(describing: start.value))
        revealReplayControl(end, in: app)
        end.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5)).tap()
        XCTAssertTrue(waitForValue(end, "6.0 seconds"), String(describing: end.value))
        XCTAssertTrue(element("export.length", in: app).label.hasPrefix("Length 0:04.0"), element("export.length", in: app).label)
        XCTAssertTrue(app.buttons["export.span.range"].isSelected, "a nudged clip is a range (T36 picker)")
        let usePoint = app.buttons["export.span.point"]
        XCTAssertTrue(usePoint.exists, "a nudged range offers the point's range back")
        attachScreenshot(app, name: "w2-08-light-nudged")
        revealReplayControl(usePoint, in: app)
        usePoint.tap()
        XCTAssertTrue(waitForValue(start, "1.5 seconds"))
        XCTAssertEqual(end.value as? String, "6.5 seconds")
        XCTAssertTrue(app.buttons["export.span.point"].isSelected)

        let create = app.buttons["export.create"]
        revealReplayControl(create, in: app)
        XCTAssertTrue(create.isEnabled)
        create.tap()
        XCTAssertTrue(app.staticTexts["export.done"].waitForExistence(timeout: 30))
        attachScreenshot(app, name: "w2-08-light-done")
    }

    @MainActor
    func testDarkSaveClipPointRangeAccessibility() throws {
        let app = openSaveClipFromPoint(appearance: .dark)
        assertPointRange(in: app)
        attachScreenshot(app, name: "w2-08-dark-point-range")
        try auditScreen(app, scrollIdentifier: "export.scroll")
    }

    @MainActor
    func testAX5SaveClipPointRangeAccessibility() throws {
        let app = openSaveClipFromPoint(appearance: .light, contentSize: .accessibility5)
        assertPointRange(in: app)
        attachScreenshot(app, name: "w2-08-ax5-point-range")
        revealReplayControl(element("export.to", in: app), in: app)
        attachScreenshot(app, name: "w2-08-ax5-point-range-times")
        try auditScreen(app, scrollIdentifier: "export.scroll")
    }

    // MARK: Helpers

    /// Records an 8 s fixture session, adds Point 1 at 3.0–4.0 s in point review and taps its card's Save clip.
    @MainActor
    private func openSaveClipFromPoint(appearance: LaunchConfiguration.Appearance, contentSize: ContentSize? = nil) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication.launchJovra(contentSize: contentSize) {
            $0.appearance = appearance; $0.library = .fresh; $0.recordFixtureSessionSeconds = 8; $0.startRoute = "sessions"
        }
        let recorded = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.session.' AND label CONTAINS %@",
                                                        "Fixture recording")).firstMatch
        XCTAssertTrue(recorded.waitForExistence(timeout: 60), "the 8 s engine recording is listed")
        openSavedSession(named: "Fixture recording", in: app)
        XCTAssertTrue(app.buttons["transport.playPause"].waitForExistence(timeout: 20))
        openPointReview(in: app)
        replace(app.textFields["review.startMs"], with: "3000", in: app)
        replace(app.textFields["review.endMs"], with: "4000", in: app)
        revealReplayControl(app.buttons["review.add.A"], in: app)
        app.buttons["review.add.A"].tap()
        XCTAssertTrue(app.buttons["review.point.1"].waitForExistence(timeout: 10))
        let saveClip = app.buttons["replay.saveClip"]
        XCTAssertTrue(saveClip.waitForExistence(timeout: 10), "the point card shows Point 1")
        revealReplayControl(saveClip, in: app)
        saveClip.tap()
        XCTAssertTrue(element("export.from", in: app).waitForExistence(timeout: 15))
        return app
    }

    /// Point 1 is 3.0–4.0 s; the default rolls make the clip 1.5–6.5 s.
    @MainActor
    private func assertPointRange(in app: XCUIApplication) {
        let point = element("export.point.title", in: app)
        XCTAssertTrue(point.waitForExistence(timeout: 5))
        XCTAssertEqual(point.label, "Point 1")
        XCTAssertEqual(element("export.point.played", in: app).label, "Played 0:03.0 to 0:04.0")
        XCTAssertEqual(element("export.point.rolls", in: app).label, "The clip adds 1.5s before and 2.5s after.")
        XCTAssertTrue(waitForValue(element("export.from", in: app), "1.5 seconds"))
        XCTAssertEqual(element("export.to", in: app).value as? String, "6.5 seconds")
        XCTAssertEqual(element("export.from", in: app).label, "Start")
        XCTAssertEqual(element("export.to", in: app).label, "End")
        XCTAssertTrue(element("export.length", in: app).label.hasPrefix("Length 0:05.0"), element("export.length", in: app).label)
        XCTAssertFalse(app.textFields["export.from"].exists, "no millisecond text fields")
        XCTAssertTrue(app.buttons["export.span.point"].isSelected, "the range is the point's")
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor
    private func waitForValue(_ element: XCUIElement, _ value: String, timeout: TimeInterval = 5) -> Bool {
        let predicate = NSPredicate { _, _ in element.value as? String == value }
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: timeout) == .completed
    }

    @MainActor
    private func replace(_ field: XCUIElement, with text: String, in app: XCUIApplication) {
        revealReplayControl(field, in: app); field.tap()
        let count = (field.value as? String)?.count ?? 0
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: count) + text + "\n")
    }
}
