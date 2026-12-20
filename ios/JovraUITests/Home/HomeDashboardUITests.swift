import XCTest

/// Home (S03, T19) in the running app: the demo numbers with their Sample badges, the sample-scope rule, the empty
/// state, the em dash, the next-step rows and their routes, the fraction popover, and the accessibility audit
/// (textClipped included) in light, dark and AX5. Scenarios come from the DEBUG seam `JOVRA_HOME_SCENARIO`
/// (Features/Home/HomeScenario.swift); the clock is fixed at 08:30 on Oct 6, the sample library's last day.
final class HomeDashboardUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: Demo

    @MainActor
    func testDemoInLightShowsTheSampleNumbersWithBadges() throws {
        let app = launch(appearance: .light, demo: true)
        try assertDemoNumbers(app)
        let pageTop = try capturedHomeAuditTop(app)
        attachScreenshot(app, name: "s03-light-demo")
        app.scrollViews.firstMatch.swipeUp(velocity: .slow)
        attachScreenshot(app, name: "s03-light-demo-lower")
        try auditHome(app, pageTop: pageTop)
    }

    /// The smoke test can inherit any number of saved sessions. Exercise the populated
    /// no-match state from a fresh deterministic library as well, starting at the top.
    @MainActor
    func testSystemPracticeOnlyFromTheTop() throws {
        let app = launch(appearance: .system, scenario: "practiceOnly")
        let tile = element(app, "home.tile.firstServes")
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        XCTAssertEqual(tile.value as? String, "no data")
        let top = try capturedHomeAuditTop(app)
        attachScreenshot(app, name: "home-system-practice")
        try auditHome(app, pageTop: top)
    }

    /// The lower screenshot test starts after a swipe. Audit the initial position separately
    /// so the greeting, sample banner and whole editorial card are covered too.
    @MainActor
    func testSystemDemoFromTheTop() throws {
        let app = launch(appearance: .system, demo: true)
        try assertDemoNumbers(app)
        try auditHome(app, pageTop: capturedHomeAuditTop(app))
    }

    /// Run under both actual simulator system appearances; no forced app color scheme.
    @MainActor
    func testDemoInSystemAppearancePassesTheAudit() throws {
        let app = launch(appearance: .system, demo: true)
        try assertDemoNumbers(app)
        let pageTop = try capturedHomeAuditTop(app)
        attachScreenshot(app, name: "s03-system-demo")
        app.scrollViews.firstMatch.swipeUp(velocity: .slow)
        attachScreenshot(app, name: "s03-system-demo-lower")
        try auditHome(app, pageTop: pageTop)
    }

    /// #581: Home with sessions of the player's own (no Sample badges), in the actual simulator appearance, scrolled
    /// down before the audit like the smoke test's inherited library.
    @MainActor
    func testStoredSessionsInSystemAppearancePassTheAudit() throws {
        let app = launch(appearance: .system, scenario: "realPlusSample")
        XCTAssertTrue(element(app, "home.tile.sessions").waitForExistence(timeout: 10))
        let pageTop = try capturedHomeAuditTop(app)
        attachScreenshot(app, name: "home-system-stored")
        app.scrollViews.firstMatch.swipeUp(velocity: .slow)
        attachScreenshot(app, name: "home-system-stored-lower")
        try auditHome(app, pageTop: pageTop)
    }

    @MainActor
    func testDemoInDarkPassesTheAudit() throws {
        let app = launch(appearance: .dark, demo: true)
        try assertDemoNumbers(app)
        let pageTop = try capturedHomeAuditTop(app)
        attachScreenshot(app, name: "s03-dark-demo")
        app.scrollViews.firstMatch.swipeUp(velocity: .slow)
        attachScreenshot(app, name: "s03-dark-demo-lower")
        try auditHome(app, pageTop: pageTop)
    }

    @MainActor
    func testDemoAtAX5PassesTheAudit() throws {
        let app = launch(appearance: .light, demo: true, contentSize: .accessibility5)
        XCTAssertTrue(element(app, "home.tile.sessions").waitForExistence(timeout: 10))
        let pageTop = try capturedHomeAuditTop(app)
        attachScreenshot(app, name: "s03-ax5-demo")
        for (part, target) in [("tiles", "home.tile.sessions"), ("latest", "home.latestSession"),
                               ("steps", "home.nextStep.review"), ("trend", "home.trend.chart")] {
            let matches = app.descendants(matching: .any).matching(identifier: target)
            XCTAssertEqual(matches.count, 1, "the evidence target must be unique: \(target)")
            let station = matches.firstMatch
            XCTAssertTrue(scrollTo(station, in: app), "show the named evidence target: \(target)")
            let viewport = try XCTUnwrap(visibleHomeViewport(app), "actual unobscured Home viewport")
            XCTAssertFalse(viewport.isNull || viewport.isEmpty)
            XCTAssertGreaterThan(station.frame.width, 0)
            XCTAssertGreaterThan(station.frame.height, 0)
            XCTAssertTrue(viewport.contains(station.frame),
                          "the screenshot must include the full \(target): \(station.frame), viewport \(viewport)")
            print("Home evidence station \(part): \(target), frame \(station.frame), viewport \(viewport)")
            attachScreenshot(app, name: "s03-ax5-demo-\(part)")
        }
        try auditHome(app, pageTop: pageTop)
    }

    @MainActor
    func testFirstServesFractionIsOneTapAway() {
        let app = launch(appearance: .light, demo: true)
        let tile = app.buttons["home.tile.firstServes"]
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        XCTAssertTrue(scrollTo(tile, in: app), "clear the tab bar before opening the fraction")
        tile.tap()
        let value = element(app, "fraction.value")
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        XCTAssertTrue(value.value as? String == "67 percent, 40 of 60, manual, sample data", "popover reads \(String(describing: value.value))")
        XCTAssertTrue(app.staticTexts["40 of 60"].exists)
        attachScreenshot(app, name: "home-light-fraction-popover")
    }

    @MainActor
    func testFractionPopoverKeepsItsCompleteValueAndDefinitionVisible() throws {
        let app = launch(appearance: .light, demo: true)
        let tile = app.buttons["home.tile.firstServes"]
        XCTAssertTrue(scrollTo(tile, in: app))
        tile.tap()
        let value = element(app, "fraction.value")
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        XCTAssertTrue(value.isHittable)
        let popover = element(app, "fraction.popover")
        let definition = app.staticTexts["Points you served in your latest match where the first serve went in, out of every point you served."]
        XCTAssertTrue(definition.exists)
        let viewport = popover.frame.intersection(app.frame)
        print("Home fraction visibility: popover \(popover.frame), value \(value.frame), definition \(definition.frame), app \(app.frame)")
        attachScreenshot(app, name: "home-light-fraction-containment")
        XCTAssertFalse(viewport.isNull || viewport.isEmpty)
        XCTAssertTrue(app.frame.contains(popover.frame), "the whole fraction presentation, including provenance, must fit the app")
        XCTAssertEqual(value.label, "First serves in · Latest match")
        XCTAssertEqual(value.value as? String, "67 percent, 40 of 60, manual, sample data")
        XCTAssertTrue(viewport.contains(value.frame), "the complete title, value and fraction must fit the presentation")
        XCTAssertTrue(viewport.contains(definition.frame), "the complete plain definition must fit the presentation")
        // Dismiss with one deliberate drag: from the sheet's top edge (beside its drag indicator) to the bottom of the
        // screen, released there. A slow swipe from the middle could travel less than the sheet's dismissal distance
        // and settle back to the medium detent (#646); this drag always carries the sheet past it.
        let sheetTop = popover.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 4))
        let screenBottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1)).withOffset(CGVector(dx: 0, dy: -4))
        sheetTop.press(forDuration: 0.1, thenDragTo: screenBottom, withVelocity: .default, thenHoldForDuration: 0)
        XCTAssertTrue(value.waitForNonExistence(timeout: 5), "the native sheet dismisses back to Home")
        XCTAssertTrue(app.buttons["tab.home"].isSelected)
        attachScreenshot(app, name: "home-light-fraction-dismissed")
    }

    @MainActor
    func testTheTrendChartIsAnAudioGraph() {
        let app = launch(appearance: .light, demo: true)
        let chart = element(app, "home.trend.chart")
        app.scrollViews.firstMatch.swipeUp(velocity: .slow)
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        XCTAssertEqual(chart.label, "First serves in by week")
        // The descriptor itself (series, axes, values) is verified in HomeDashboardTests; XCUITest exposes only that
        // the element is the chart VoiceOver offers "Chart details" and the Audio Graph on.
        let value = element(app, "home.trend.value")
        XCTAssertTrue((value.value as? String)?.contains("+4 percentage points vs last week") == true,
                      "trend value: \(String(describing: value.value))")
    }

    @MainActor
    func testWeeklyTrendAccessiblePointsReportTheActualPercentages() throws {
        let app = launch(appearance: .light, demo: true)
        try assertDemoNumbers(app)
        let charts = app.descendants(matching: .any).matching(identifier: "home.trend.chart")
        XCTAssertEqual(charts.count, 1)
        let chart = charts.firstMatch
        XCTAssertTrue(scrollTo(chart, in: app), "read the actual whole chart clear of both bars")
        let viewport = try XCTUnwrap(visibleHomeViewport(app))
        XCTAssertTrue(viewport.contains(chart.frame))
        let snapshot = XCTAttachment(string: app.debugDescription)
        snapshot.name = "home-trend-accessible-point-values"
        snapshot.lifetime = .keepAlways
        add(snapshot)
        attachScreenshot(app, name: "home-trend-accessible-percentages")
        for (week, expected) in [("Wk 1", "48%"), ("Wk 2", "55%"), ("Wk 3", "63%"), ("Wk 4", "67%")] {
            let points = chart.descendants(matching: .any).matching(NSPredicate(format: "label == %@", week))
            XCTAssertEqual(points.count, 1, "one accessible data point for \(week)")
            let point = points.firstMatch
            print("Home chart AX point: \(point.label), value \(String(describing: point.value)), frame \(point.frame)")
            XCTAssertEqual(point.value as? String, expected, "the actual percentage, not the sum of decorative marks")
        }
    }

    // MARK: Sample-scope rule

    @MainActor
    func testOneRealSessionBesideTheSamplesCountsOnlyItselfWithoutSampleBadges() throws {
        let app = launch(appearance: .light, scenario: "realPlusSample")
        XCTAssertTrue(app.heading("Good morning.").waitForExistence(timeout: 10),
                      "an existing blank profile must not borrow Jon from the session")
        let sessions = element(app, "home.tile.sessions")
        XCTAssertTrue(sessions.waitForExistence(timeout: 10))
        XCTAssertEqual(sessions.value as? String, "1")
        XCTAssertEqual(element(app, "home.tile.onCourt").value as? String, "54 minutes")
        XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Sample data")).count, 0,
                       "no Sample badge anywhere once a session of your own exists")
        XCTAssertFalse(element(app, "home.trend.sample").exists)
        attachScreenshot(app, name: "home-light-real-plus-sample")
        try auditHome(app)
    }

    // MARK: Empty and no data

    @MainActor
    func testFreshInstallShowsTheEmptyStateInLight() throws {
        let app = launch(appearance: .light, scenario: "empty")
        try assertEmptyState(app)
        attachScreenshot(app, name: "s03-light-empty")
        try auditHome(app)
    }

    @MainActor
    func testFreshInstallShowsTheEmptyStateInDark() throws {
        let app = launch(appearance: .dark, scenario: "empty")
        try assertEmptyState(app)
        attachScreenshot(app, name: "s03-dark-empty")
        try auditHome(app)
    }

    @MainActor
    func testFreshInstallShowsTheEmptyStateAtAX5() throws {
        let app = launch(appearance: .light, scenario: "empty", contentSize: .accessibility5)
        XCTAssertTrue(element(app, "home.empty").waitForExistence(timeout: 10))
        attachScreenshot(app, name: "s03-ax5-empty")
        try auditHome(app)
    }

    @MainActor
    func testEmptyStateActionsOpenRecordAndImport() {
        let app = launch(appearance: .light, scenario: "empty")
        let importVideo = app.buttons["home.empty.import"]
        XCTAssertTrue(scrollTo(importVideo, in: app))
        importVideo.tap()
        XCTAssertTrue(app.heading("Bring your game in").waitForExistence(timeout: 5), "Import opens on the Sessions tab")
        app.buttons["tab.home"].tap()
        let record = app.buttons["home.empty.record"]
        XCTAssertTrue(scrollTo(record, in: app))
        record.tap()
        XCTAssertTrue(app.buttons["tab.record"].waitForSelection())
    }

    @MainActor
    func testNoMatchYetShowsAnEmDashNeverZeroPercent() {
        let app = launch(appearance: .light, scenario: "practiceOnly")
        let tile = element(app, "home.tile.firstServes")
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        XCTAssertEqual(tile.value as? String, "no data")
        XCTAssertTrue(tile.label.contains("No match yet"))
        XCTAssertFalse((tile.value as? String)?.contains("0") == true, "never a fake 0%")
        attachScreenshot(app, name: "home-light-no-match-yet")
    }

    @MainActor
    func testViewAllHasOneAccessibleButtonAndOpensSessions() {
        let app = launch(appearance: .system, scenario: "practiceOnly")
        let buttons = app.buttons.matching(identifier: "home.viewAll")
        let button = buttons.firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        XCTAssertEqual(buttons.count, 1)
        XCTAssertEqual(button.label, "View all")
        XCTAssertTrue(scrollTo(button, in: app))
        XCTAssertGreaterThanOrEqual(button.frame.height, 44)
        button.tap()
        XCTAssertTrue(app.buttons["tab.sessions"].waitForSelection())
    }

    // MARK: Next steps

    @MainActor
    func testNeedsReviewOpensPointReviewOnNeedsReview() {
        let app = launch(appearance: .light, scenario: "needsReview")
        let row = app.buttons["home.nextStep.review"]
        XCTAssertTrue(scrollTo(row, in: app))
        XCTAssertEqual(row.label, "Finish reviewing")
        XCTAssertEqual(row.value as? String, "Review 8 flagged points in Jon vs Alex")
        attachScreenshot(app, name: "home-light-next-step-review")
        row.tap()
        XCTAssertTrue(app.heading("Point review").waitForExistence(timeout: 5))
        let payload = element(app, "placeholder.payload")
        XCTAssertTrue(payload.waitForExistence(timeout: 5))
        XCTAssertTrue(payload.label.contains("home-review-1") && payload.label.contains("Needs review"),
                      "the route carries the session and the Needs review filter: \(payload.label)")
    }

    @MainActor
    func testLocalOnlyOpensStorage() {
        let app = launch(appearance: .light, scenario: "localOnly")
        let row = app.buttons["home.nextStep.backUp"]
        XCTAssertTrue(scrollTo(row, in: app))
        XCTAssertEqual(row.label, "Back up Jon vs Alex")
        attachScreenshot(app, name: "home-light-next-step-backup")
        row.tap()
        XCTAssertTrue(app.heading("Storage and backup").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tab.profile"].isSelected)
    }

    @MainActor
    func testSavedWithGapsOpensThatSession() {
        assertResumeRow(scenario: "savedWithGaps", session: "home-gaps-1", screenshot: "home-light-next-step-resume")
    }

    @MainActor
    func testInterruptedOpensThatSession() {
        assertResumeRow(scenario: "interrupted", session: "home-partial-1", screenshot: nil)
    }

    // MARK: Helpers

    /// The full audit (every type) over the whole page. Home opts in to the helper's documented "unplaced contrast
    /// under the tab bar" exception (#581): the stored-session page in system Light failed only with an element-less
    /// "Contrast failed for SwiftUI.AccessibilityNode" after the audit itself moved the page 59.67 pt, leaving card
    /// text under the tab bar. A 7 pt sweep of three stored-session states found 231 contrast findings at settled
    /// positions, every one on the lone dash or on text within 16 pt of the tab bar, none on fully visible text
    /// (evidence/ios/t19-home-contrast-offmain/581-attribution.md). Each use is logged with the text under the bar;
    /// any placed finding, any other audit type, and any element-less finding with nothing under the bar still fail.
    @MainActor
    private func auditHome(_ app: XCUIApplication, pageTop: CGFloat? = nil) throws {
        try auditScreen(app, pageTop: pageTop, allowUnplacedContrastUnderTabBar: true)
    }

    @MainActor
    private func assertResumeRow(scenario: String, session: String, screenshot: String?) {
        let app = launch(appearance: .light, scenario: scenario)
        let row = app.buttons["home.nextStep.resume"]
        XCTAssertTrue(scrollTo(row, in: app))
        XCTAssertEqual(row.label, "Pick up your interrupted session")
        XCTAssertTrue((row.value as? String)?.hasPrefix("Jon vs Alex stopped early.") == true)
        if let screenshot { attachScreenshot(app, name: screenshot) }
        row.tap()
        XCTAssertTrue(app.buttons["tab.home"].waitForNonExistence(timeout: 5), "replay covers the tabs")
        XCTAssertTrue(element(app, "replay.scroll").waitForExistence(timeout: 5), "the replay route opened for \(session)")
    }

    @MainActor
    private func assertDemoNumbers(_ app: XCUIApplication) throws {
        XCTAssertTrue(app.heading("Good morning, Jon.").waitForExistence(timeout: 10))
        let sessions = element(app, "home.tile.sessions")
        XCTAssertTrue(sessions.waitForExistence(timeout: 10))
        XCTAssertEqual(sessions.label, "Sessions, Last 4 weeks")
        XCTAssertEqual(sessions.value as? String, "8, sample data")
        XCTAssertEqual(element(app, "home.tile.onCourt").value as? String, "6 hours, 42 minutes, sample data")
        let firstServes = app.buttons["home.tile.firstServes"]
        XCTAssertEqual(firstServes.label, "First serves in, Latest match")
        XCTAssertEqual(firstServes.value as? String, "67 percent, 40 of 60, manual, sample data")
        let latest = element(app, "home.latestSession")
        XCTAssertTrue(latest.label.hasPrefix("Jon vs Alex, Jon won 6–4, 6–3, 54 minutes, Singles"), "latest: \(latest.label)")
        // The tiles' badge, the latest session's and the trend section's; every tile also says "sample data".
        XCTAssertTrue(element(app, "home.tiles.sample").exists)
        XCTAssertTrue(element(app, "home.trend.sample").exists)
        XCTAssertGreaterThanOrEqual(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Sample data")).count, 3)
    }

    @MainActor
    private func assertEmptyState(_ app: XCUIApplication) throws {
        XCTAssertTrue(element(app, "home.empty").waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Your first session shows up here."].exists)
        XCTAssertTrue(app.buttons["home.empty.record"].exists)
        XCTAssertTrue(app.buttons["home.empty.import"].exists)
        XCTAssertFalse(element(app, "home.tiles").exists, "no zero-filled tiles")
        XCTAssertFalse(app.staticTexts["0"].exists)
        XCTAssertTrue(app.heading("Good morning.").exists, "no name without a session or profile")
    }

    @MainActor
    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor
    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        guard element.waitForExistence(timeout: 10) else { return false }
        guard let viewport = visibleHomeViewport(app) else { return false }
        // Reject geometric clipping before asking AX for hittability of an offscreen element.
        func isClear() -> Bool { viewport.contains(element.frame) && element.isHittable }
        for _ in 0..<6 where !isClear() {
            let frame = element.frame
            guard frame.width > 0, frame.width <= viewport.width,
                  frame.height > 0, frame.height <= viewport.height else { return false }
            let shift = max(-viewport.height / 3, min(viewport.height / 3, viewport.midY - frame.midY))
            guard shift.isFinite, abs(shift) >= 1 else { return false }
            // Home's cards have a 20pt horizontal inset. Pan in their blank left margin, with both
            // endpoints inside the unobscured viewport. Holding at the end avoids an inertial fling
            // that would jump this 351pt AX5 row between the status bar and the tabs.
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let start = origin.withOffset(CGVector(dx: viewport.minX - app.frame.minX + 10,
                                                   dy: viewport.midY - app.frame.minY))
            let end = origin.withOffset(CGVector(dx: viewport.minX - app.frame.minX + 10,
                                                 dy: viewport.midY - app.frame.minY + shift))
            print("Home bounded pan: target \(element.identifier), frame \(frame), viewport \(viewport), shift \(shift)")
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        return isClear()
    }

    private enum AuditGeometryError: Error { case unavailable }

    @MainActor
    private func capturedHomeAuditTop(_ app: XCUIApplication) throws -> CGFloat {
        let lockups = app.descendants(matching: .any).matching(identifier: "brand.lockup")
        let bars = XCUIApplication(bundleIdentifier: "com.apple.springboard").statusBars
        let scroll = app.scrollViews.firstMatch
        let tabs = app.otherElements["tabBar"]
        let profiles = app.buttons.matching(identifier: "home.profile")
        guard lockups.count == 1, bars.count == 1, profiles.count == 1, scroll.exists, tabs.exists else {
            XCTFail("Expected the actual initial Home content edge and system bars")
            throw AuditGeometryError.unavailable
        }
        let lockup = lockups.firstMatch.frame
        let profile = profiles.firstMatch.frame
        let status = bars.firstMatch.frame
        let frame = scroll.frame.intersection(app.frame)
        // The first HStack centres a 40pt logo beside a 52pt profile control. Its row starts
        // at the upper child edge, then JovraScreen adds Space.x1 (8pt) from the content edge.
        let top = AccessibilityAudit.pageTop(onTabScreen: true, lockupTop: lockup.minY,
                                             explicit: nil, accessoryTop: profile.minY)
        let bottom = min(frame.maxY, tabs.frame.minY)
        guard !lockup.isEmpty, app.frame.contains(lockup), !profile.isEmpty, app.frame.contains(profile), !status.isEmpty,
              !frame.isNull, !frame.isEmpty, status.intersects(app.frame),
              top.isFinite, bottom.isFinite, status.maxY.isFinite,
              top >= max(frame.minY, status.maxY), bottom > top else {
            XCTFail("The measured initial Home content edge is not clear of the real system bars")
            throw AuditGeometryError.unavailable
        }
        print("Home audit initial geometry: scroll \(frame), lockup \(lockup), profile \(profile), status \(status), content edge \(top)")
        return top
    }

    @MainActor
    private func visibleHomeViewport(_ app: XCUIApplication) -> CGRect? {
        // The ScrollView's AX frame includes the status bar and tabs. Require actual system geometry;
        // no guessed safe-area inset may qualify an evidence station or a tap under either overlay.
        let statusBars = XCUIApplication(bundleIdentifier: "com.apple.springboard").statusBars
        guard statusBars.count == 1, app.otherElements["tabBar"].exists else { return nil }
        let status = statusBars.firstMatch.frame
        let scroll = app.scrollViews.firstMatch.frame.intersection(app.frame)
        let top = max(scroll.minY, status.maxY + 8)
        let bottom = min(scroll.maxY, app.otherElements["tabBar"].frame.minY - 8)
        guard !status.isEmpty, !scroll.isNull, !scroll.isEmpty, scroll.minX.isFinite,
              scroll.width.isFinite, scroll.width > 20,
              status.intersects(app.frame), top.isFinite, bottom.isFinite, bottom > top else { return nil }
        return CGRect(x: scroll.minX, y: top, width: scroll.width, height: bottom - top)
    }

    @MainActor
    private func launch(appearance: LaunchConfiguration.Appearance, demo: Bool = false, scenario: String? = nil,
                        contentSize: ContentSize? = nil) -> XCUIApplication {
        let app = XCUIApplication.jovra(contentSize: contentSize) {
            $0.appearance = appearance
            $0.library = .fresh
            if demo { $0.demo = .sample; $0.profile = .fresh }
        }
        if let scenario { app.launchEnvironment["JOVRA_HOME_SCENARIO"] = scenario }
        app.launchEnvironment["JOVRA_HOME_NOW"] = Self.morningOfOctober6
        app.launch()
        if demo {
            let explore = app.buttons["welcome.exploreDemo"]
            XCTAssertTrue(explore.waitForExistence(timeout: 10))
            explore.tap()
            XCTAssertTrue(element(app, "home.demoBanner").waitForExistence(timeout: 10),
                          "the demo uses the actual Sample profile")
        }
        return app
    }

    /// 08:30 on Oct 6, 2026 on this simulator's clock: morning, and the day the sample library's window ends.
    private static var morningOfOctober6: String {
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 6, hour: 8, minute: 30))!
        return ISO8601DateFormatter().string(from: date)
    }
}

private extension XCUIElement {
    @MainActor
    func waitForSelection(timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if isSelected { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return isSelected
    }
}
