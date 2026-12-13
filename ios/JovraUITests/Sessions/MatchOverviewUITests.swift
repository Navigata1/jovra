import XCTest

/// T22's first saved-match journey. The T30 destination is intentionally still a placeholder.
final class MatchOverviewUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    private enum SetupError: Error { case unsafeViewport, unreachableTarget }
    private let demoID = "b75c57d3-04df-5b4d-b969-32ed5cbfd97a"

    @MainActor
    func testChartEndOpensTheLastScoringPoint() throws {
        let app = XCUIApplication.jovra { $0.demo = .sample; $0.startRoute = "sessions" }
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.heading("Your sessions").waitForExistence(timeout: 15))
        let overview = app.buttons["library.overview.\(demoID)"]
        try reveal(overview, in: app)
        overview.tap()
        let chart = app.descendants(matching: .any)["matchOverview.momentum.chart"]
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        try reveal(chart, in: app)
        chart.coordinate(withNormalizedOffset: .init(dx: 0.998, dy: 0.5)).tap()
        XCTAssertTrue(app.otherElements["replay.session.\(demoID)"].waitForExistence(timeout: 10))
        // The fixture's final point starts at 3,228,736 ms.
        let title = app.staticTexts["replay.point.title"]
        let expected = NSPredicate(format: "label == %@", "Point 124 · 3 shots")
        let ready = XCTNSPredicateExpectation(predicate: expected, object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 12), .completed)
        XCTAssertEqual(app.staticTexts["replay.point.detail"].label, "Set 2 · Game 9 · Jon serving · 5–3, AD–40")
        XCTAssertTrue(app.staticTexts["replay.time"].label.hasPrefix("53:48"))
        attachScreenshot(app, name: "s10-story-last-point")
    }

    @MainActor
    func testMatchStoryTableOpensSecondPointInReplay() throws {
        let app = XCUIApplication.jovra { $0.demo = .sample; $0.startRoute = "sessions" }
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.heading("Your sessions").waitForExistence(timeout: 15))
        let overview = app.buttons["library.overview.\(demoID)"]
        try reveal(overview, in: app)
        overview.tap()
        let table = app.buttons["matchOverview.momentum.table"]
        XCTAssertTrue(table.waitForExistence(timeout: 10))
        try reveal(table, in: app)
        table.tap()
        let second = app.buttons["matchOverview.momentum.row.2"]
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertTrue(second.isHittable)
        second.tap()
        XCTAssertTrue(app.otherElements["replay.session.\(demoID)"].waitForExistence(timeout: 10))
        // The fixture's second point starts at 16,390 ms, with Jon serving at 15–0.
        let title = app.staticTexts["replay.point.title"]
        let expected = NSPredicate(format: "label == %@", "Point 2 · 2 shots")
        let ready = XCTNSPredicateExpectation(predicate: expected, object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 12), .completed)
        XCTAssertEqual(app.staticTexts["replay.point.detail"].label, "Set 1 · Game 1 · Jon serving · 0–0, 15–0")
        XCTAssertTrue(app.staticTexts["replay.time"].label.contains("0:16"))
        attachScreenshot(app, name: "s10-story-second-point")
    }

    @MainActor
    func testMomentumTableOpensFromTheSavedMatchAndReturnsToItsChart() throws {
        try checkStory("light")
    }

    @MainActor func testMomentumInDark() throws { try checkStory("dark") }
    @MainActor func testMomentumAtAX5() throws { try checkStory("ax5") }

    @MainActor private func checkStory(_ variant: String) throws {
        let app = XCUIApplication.jovra(contentSize: variant == "ax5" ? .accessibility5 : nil) {
            $0.appearance = variant == "dark" ? .dark : .light
            $0.demo = .sample
            $0.startRoute = "sessions"
        }
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.heading("Your sessions").waitForExistence(timeout: 15))
        let overview = app.buttons["library.overview.\(demoID)"]
        try reveal(overview, in: app)
        overview.tap()
        let table = app.buttons["matchOverview.momentum.table"]
        XCTAssertTrue(table.waitForExistence(timeout: 10))
        try reveal(table, in: app)
        let chart = app.descendants(matching: .any)["matchOverview.momentum.chart"]
        XCTAssertTrue(chart.exists)
        XCTAssertTrue(app.staticTexts["8 need review"].exists)
        attachScreenshot(app, name: "s09-\(variant)-match-story")
        table.tap()
        let first = app.descendants(matching: .any)["matchOverview.momentum.row.1"]
        let sheet = app.otherElements["sheet.container"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(sheet.staticTexts["8 need review"].exists)
        if variant == "ax5" {
            // The legend alone can fill the screen. Pan through the list by less than
            // half a viewport so the first row cannot be skipped by a fling.
            let list = sheet.scrollViews.firstMatch
            XCTAssertTrue(list.exists)
            for _ in 0..<6 {
                if first.exists && list.frame.contains(first.frame) { break }
                list.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.75))
                    .press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.4)),
                           withVelocity: .slow, thenHoldForDuration: 0.1)
            }
        }
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(first.label.contains("Point 1"))
        XCTAssertTrue(first.label.contains("of 1."))
        attachScreenshot(app, name: "s09-\(variant)-match-story-table")
        try auditSheet(app)
        app.buttons["matchOverview.momentum.done"].tap()
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        XCTAssertTrue(chart.exists)
    }

    @MainActor
    func testLibraryOverviewFractionsReplayAndExistingReviewRoute() throws {
        let app = XCUIApplication.jovra { $0.appearance = .light; $0.demo = .sample; $0.startRoute = "sessions" }
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.heading("Your sessions").waitForExistence(timeout: 15))
        // The original default card action is still Replay, not the new overview action.
        openSavedSession(named: "Jon vs Alex", in: app)
        XCTAssertTrue(app.otherElements["replay.session.\(demoID)"].waitForExistence(timeout: 10),
                      "Replay must be bound to this exact saved session, regardless of original availability")
        app.buttons["replay.close"].tap()
        XCTAssertTrue(app.buttons["replay.close"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.heading("Your sessions").waitForExistence(timeout: 10))
        let overview = app.buttons["library.overview.\(demoID)"]
        try reveal(overview, in: app)
        XCTAssertEqual(overview.label, "Match overview for Jon vs Alex")
        overview.tap()
        XCTAssertTrue(app.heading("Match overview").waitForExistence(timeout: 10))
        let side = app.descendants(matching: .any).matching(identifier: "matchOverview.side.A")
        XCTAssertTrue(side.firstMatch.waitForExistence(timeout: 10), "The actual saved snapshot must finish loading")
        XCTAssertEqual(side.count, 1)
        XCTAssertTrue(side.element.label.contains("Jon"))
        XCTAssertTrue(side.element.label.contains("Set 1: 6"), side.element.label)
        XCTAssertTrue(side.element.label.contains("Set 2: 6"), side.element.label)
        XCTAssertTrue(side.element.label.contains("WIN"))
        for (key, expected) in [("points", "124"), ("pointsWon", "58%"), ("firstServes", "67%"),
                                ("shots", "386"), ("firstServePointsWon", "70%"), ("reviewCompletion", "116 of 124")] {
            let metric = app.buttons["matchOverview.metric.\(key)"]
            try reveal(metric, in: app)
            XCTAssertTrue(metric.label.contains(expected), metric.label)
            XCTAssertTrue(metric.label.contains("Sample"), "Every demo value remains labelled")
        }
        let won = app.buttons["matchOverview.metric.pointsWon"]
        try reveal(won, in: app)
        XCTAssertTrue(won.label.contains("Manual"), won.label)
        XCTAssertTrue(won.label.contains("Includes 8 unreviewed points"), won.label)
        won.tap()
        let details = app.scrollViews["matchOverview.metricDetails"]
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        XCTAssertTrue(details.staticTexts["72 of 124"].exists)
        XCTAssertTrue(details.staticTexts["Points won by this side out of all scoring points with a known winner."].exists)
        try dismissDetails(in: app, scroll: details)
        XCTAssertTrue(details.waitForNonExistence(timeout: 5))
        attachScreenshot(app, name: "s09-saved-match-fractions")

        let watch = app.buttons["matchOverview.watch"]
        try reveal(watch, in: app)
        watch.tap()
        XCTAssertTrue(app.buttons["replay.close"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.otherElements["replay.session.\(demoID)"].waitForExistence(timeout: 10),
                      "Replay must be bound to this exact saved session, regardless of original availability")
        app.buttons["replay.close"].tap()
        XCTAssertTrue(app.buttons["replay.close"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.heading("Match overview").waitForExistence(timeout: 10))
        let review = app.buttons["matchOverview.review"]
        try reveal(review, in: app)
        XCTAssertEqual(review.label, "Review 8 flagged points")
        review.tap()
        XCTAssertTrue(app.heading("Point review").waitForExistence(timeout: 10))
        XCTAssertEqual(app.descendants(matching: .any)["placeholder.ticket"].label, "Built in ticket T30")
        let payload = app.descendants(matching: .any)["placeholder.payload"].label
        XCTAssertTrue(payload.contains(demoID), payload)
        XCTAssertTrue(payload.contains("Filter: Needs review"), payload)
        app.buttons["pointReview.close"].tap()
        XCTAssertTrue(app.buttons["pointReview.close"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.heading("Match overview").waitForExistence(timeout: 10))
        let back = app.buttons["matchOverview.back"]
        try reveal(back, in: app)
        back.tap()
        XCTAssertTrue(app.heading("Your sessions").waitForExistence(timeout: 10))
    }

    @MainActor
    func testPointEndingsAndRallyLengthsInSavedMatch() throws {
        let app = XCUIApplication.jovra { $0.appearance = .light; $0.demo = .sample; $0.startRoute = "sessions" }
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        let overview = app.buttons["library.overview.\(demoID)"]
        try reveal(overview, in: app)
        overview.tap()
        XCTAssertTrue(app.heading("Match overview").waitForExistence(timeout: 10))
        let endings = app.buttons["matchOverview.endings"]
        XCTAssertTrue(endings.waitForExistence(timeout: 10), "A saved match must offer its point-ending breakdown")
        try reveal(endings, in: app)
        endings.tap()
        // These independent counts are specified in jon-vs-alex.stats.csv, including the unknown rally bucket.
        func check(_ key: String, _ title: String, _ count: Int) throws {
            let metric = app.buttons["matchOverview.metric.\(key)"]
            try reveal(metric, in: app)
            let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ","))
            let words = metric.label.components(separatedBy: separators).filter { !$0.isEmpty }
            let expected = title.components(separatedBy: " ") + [String(count)]
            XCTAssertEqual(Array(words.prefix(expected.count)), expected, metric.label)
            XCTAssertTrue(metric.label.contains("Sample"), metric.label)
        }
        try check("aces", "Aces", 4)
        try check("doubleFaults", "Double faults", 3)
        try check("serviceWinners", "Service winners", 3)
        try check("winners", "Winners", 23)
        try check("forcedErrors", "Forced errors", 10)
        try check("unforcedErrors", "Unforced errors", 14)
        let rallies = app.buttons["matchOverview.rallies"]
        try reveal(rallies, in: app)
        rallies.tap()
        try check("rallyLength.0-4", "0–4 strokes", 104)
        try check("rallyLength.5-8", "5–8 strokes", 19)
        try check("rallyLength.9+", "9 or more strokes", 1)
        try check("rallyLength.unknown", "Unknown rally length", 0)
        let unknown = app.buttons["matchOverview.metric.rallyLength.unknown"]
        unknown.tap()
        let details = app.scrollViews["matchOverview.metricDetails"]
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        XCTAssertTrue(details.staticTexts["Played points without a recorded rally length."].exists)
    }

    @MainActor
    func testServiceReturnAndBreakPointFractionsInSavedMatch() throws {
        let app = XCUIApplication.jovra { $0.appearance = .light; $0.demo = .sample; $0.startRoute = "sessions" }
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        let overview = app.buttons["library.overview.\(demoID)"]
        try reveal(overview, in: app)
        overview.tap()
        XCTAssertTrue(app.heading("Match overview").waitForExistence(timeout: 10))
        let breakdown = app.buttons["matchOverview.breakdown"]
        XCTAssertTrue(breakdown.waitForExistence(timeout: 8))
        try reveal(breakdown, in: app)
        breakdown.tap()
        // Expected fractions come from the independent sample stats.csv.
        let metrics = [("servicePointsWon", "40 of 60"), ("secondServePointsWon", "12 of 20"),
                       ("returnPointsWon", "32 of 64"), ("breakPointsSaved", "3 of 5"),
                       ("breakPointsConverted", "4 of 8")]
        for (key, fraction) in metrics {
            let card = app.buttons["matchOverview.metric.\(key)"]
            try reveal(card, in: app)
            XCTAssertTrue(card.label.contains(fraction), card.label)
            XCTAssertTrue(card.label.contains("Sample"), card.label)
            if key == "secondServePointsWon" {
                XCTAssertTrue(card.label.contains("Points won after a 1st-serve fault"), card.label)
                card.tap()
                let details = app.scrollViews["matchOverview.metricDetails"]
                XCTAssertTrue(details.waitForExistence(timeout: 5))
                XCTAssertTrue(details.staticTexts["Points won after a first-serve fault. The denominator includes double faults."].exists)
                try dismissDetails(in: app, scroll: details)
                XCTAssertTrue(details.waitForNonExistence(timeout: 5))
            }
        }
    }

    @MainActor
    private func dismissDetails(in app: XCUIApplication, scroll: XCUIElement) throws {
        let done = app.buttons["matchOverview.metricDetails.close"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        let frame = done.frame
        let status = try statusRegions(in: app)
        XCTAssertTrue(done.isHittable && app.windows.firstMatch.frame.contains(frame))
        XCTAssertGreaterThanOrEqual(frame.width, 44)
        XCTAssertGreaterThanOrEqual(frame.height, 44)
        XCTAssertLessThanOrEqual(frame.maxY, scroll.frame.minY + 1, "Done stays in the sheet header")
        XCTAssertFalse(status.contains { $0.intersects(frame) })
        done.tap()
    }

    /// SpringBoard exposes both displays on an unfolded device. Its active status bar can
    /// span the window while its visible controls occupy only a corner inside that window.
    @MainActor
    private func statusRegions(in app: XCUIApplication) throws -> [CGRect] {
        let window = app.windows.firstMatch.frame
        let bars = XCUIApplication(bundleIdentifier: "com.apple.springboard").statusBars.allElementsBoundByIndex
            .filter { $0.exists && abs($0.frame.width - window.width) <= 1 && abs($0.frame.minX - window.minX) <= 1
                && abs($0.frame.minY - window.minY) <= 1 }
        guard !bars.isEmpty else {
            XCTFail("Expected a status bar matching the foreground display")
            throw SetupError.unsafeViewport
        }
        // Older runtimes can expose overlapping status bars for the same window.
        // Treat controls from every matching bar as occupied when measuring a target.
        var nodes = try bars.map { try $0.snapshot() }
        var regions: [CGRect] = []
        while let node = nodes.popLast() {
            let rect = node.frame.intersection(window)
            guard !rect.isNull, !rect.isEmpty else { continue }
            if rect == window {
                nodes.append(contentsOf: node.children)
            } else {
                regions.append(rect)
            }
        }
        guard !regions.isEmpty else {
            XCTFail("The foreground display has no measurable status controls")
            throw SetupError.unsafeViewport
        }
        return regions
    }

    /// A bounded measured pan in the blank screen gutter. No partial/covered target or coordinate tap fallback.
    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) throws {
        let scroll = app.scrollViews.firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 10))
        let status = try statusRegions(in: app)
        for _ in 0..<16 {
            var viewport = scroll.frame.intersection(app.frame)
            let tabs = app.otherElements["tabBar"]
            if tabs.exists { viewport.size.height = min(viewport.maxY, tabs.frame.minY) - viewport.minY }
            // Only status controls in the target's horizontal span can cover it. The unfolded
            // display places these at one side, leaving the opposite top corner available.
            let frame = element.exists ? element.frame : viewport
            let covered = status.filter { $0.maxX > frame.minX && $0.minX < frame.maxX }
            let top = max(viewport.minY, covered.map(\.maxY).max() ?? viewport.minY)
            viewport = CGRect(x: viewport.minX, y: top, width: viewport.width, height: max(0, viewport.maxY - top))
            let clear = viewport.insetBy(dx: 8, dy: 8)
            guard clear.height.isFinite, clear.width.isFinite, clear.height >= 44, clear.width >= 44 else {
                XCTFail("No owned visible scroll viewport"); throw SetupError.unsafeViewport
            }
            if element.exists, clear.contains(element.frame), element.isHittable { return }
            let error = element.exists ? element.frame.midY - clear.midY : clear.height / 3
            guard error.isFinite else { throw SetupError.unreachableTarget }
            // AX5 cards can be taller than a viewport. Start opposite the direction
            // of travel so a long pan stays inside the gutter even at maximum text size.
            let limit = clear.height * 0.8
            let movement = max(-limit, min(limit, error))
            let originY = clear.midY + movement / 2
            let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
                dx: viewport.minX + 8 - app.frame.minX, dy: originY - app.frame.minY))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -movement)),
                        withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTFail("Expected the entire native target inside the owned viewport: \(element)")
        throw SetupError.unreachableTarget
    }
}
