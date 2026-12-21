import XCTest
import UIKit

/// T07: every destination of the navigation model, visited through the launch harness
/// (`-startRoute <launch name>`). Unbuilt destinations name their ticket; built destinations show
/// their actual feature or explicit missing-session state and pass the accessibility audit; every full-screen route has a top-leading Close control of at
/// least 44 × 44 pt labelled "Close <screen>", hides the tab bar, and returns to the tabs when closed.
///
/// The expected names, tickets and labels are written out here by hand (the app's catalog must match
/// them, not the other way round).
final class NavigationRoutesUITests: XCTestCase {
    struct Expected {
        var launchName: String
        var title: String
        var ticket: String
        var closeLabel: String?
    }

    static let preShell: [Expected] = [
        // T18 built both: their headings are the screens' own titles.
        .init(launchName: "welcome", title: "See your game.", ticket: "T18"),
        .init(launchName: "onboarding", title: "Make it your game", ticket: "T18"),
    ]

    static let pushes: [Expected] = [
        .init(launchName: "sessions.matchOverview", title: "Match overview", ticket: "T22"),
        .init(launchName: "sessions.practiceOverview", title: "Practice overview", ticket: "T22"),
        .init(launchName: "insights.shotMap", title: "Shot map", ticket: "T41"),
        .init(launchName: "insights.serveLab", title: "Serve Lab", ticket: "T43"),
        .init(launchName: "insights.strokeLab", title: "Stroke Lab", ticket: "T42"),
        .init(launchName: "insights.progress", title: "Progress", ticket: "T48"),
        .init(launchName: "insights.drillDetail", title: "Drill", ticket: "T47"),
        .init(launchName: "profile.racketVault", title: "Racket Vault", ticket: "T49"),
        .init(launchName: "profile.stringJournal", title: "String journal", ticket: "T49"),
        .init(launchName: "profile.storage", title: "Storage and backup", ticket: "T51"),
        .init(launchName: "profile.settings", title: "Settings", ticket: "T56"),
        .init(launchName: "profile.spaceSaver", title: "Space Saver", ticket: "T55"),
        .init(launchName: "profile.diagnostics", title: "Diagnostics", ticket: "T57"),
        .init(launchName: "profile.recordingRules", title: "Recording rules", ticket: "T58"),
    ]

    static let fullScreens: [Expected] = [
        .init(launchName: "capture", title: "Capture", ticket: "T17", closeLabel: "Close capture"),
        .init(launchName: "replay", title: "Match replay", ticket: "T28", closeLabel: "Close replay"),
        .init(launchName: "compare", title: "Compare", ticket: "T45", closeLabel: "Close compare"),
        .init(launchName: "pointReview", title: "Point review", ticket: "T30", closeLabel: "Close point review"),
        .init(launchName: "highlightReel", title: "Highlight reel", ticket: "T37", closeLabel: "Close highlight reel"),
        .init(launchName: "drillSession", title: "Drill session", ticket: "T47", closeLabel: "Close drill session"),
        .init(launchName: "processing", title: "Processing", ticket: "T27", closeLabel: "Close processing"),
    ]

    static let sheets: [Expected] = [
        .init(launchName: "sheet.pointEditor", title: "Point editor", ticket: "T29", closeLabel: "Close point editor"),
        .init(launchName: "sheet.clipExport", title: "Clip export", ticket: "T36", closeLabel: "Close clip export"),
        .init(launchName: "sheet.sharePack", title: "Share Pack", ticket: "T38", closeLabel: "Close Share Pack"),
        .init(launchName: "sheet.capabilityDetail", title: "How this was measured", ticket: "T12", closeLabel: "Close how this was measured"),
        .init(launchName: "sheet.trash", title: "Trash", ticket: "T20", closeLabel: "Close trash"),
        .init(launchName: "sheet.goal", title: "Goal", ticket: "T48", closeLabel: "Close goal"),
        .init(launchName: "sheet.consentAttach", title: "Consent", ticket: "T58", closeLabel: "Close consent"),
        .init(launchName: "sheet.calibration", title: "Calibration", ticket: "T23", closeLabel: "Close calibration"),
        .init(launchName: "sheet.stringBroke", title: "String broke", ticket: "T50", closeLabel: "Close string broke"),
        .init(launchName: "sheet.restore", title: "Restore a session", ticket: "T54", closeLabel: "Close restore a session"),
        .init(launchName: "sheet.comparisonPicker", title: "Choose two recordings", ticket: "T45", closeLabel: "Close choose two recordings"),
        .init(launchName: "sheet.driveAccount", title: "Google Drive account", ticket: "T53", closeLabel: "Close Google Drive account"),
        .init(launchName: "sheet.account", title: "Account", ticket: "T56", closeLabel: "Close account"),
        .init(launchName: "sheet.deleteAllData", title: "Delete all JOVRA data", ticket: "T57", closeLabel: "Close delete all JOVRA data"),
    ]

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: Catalog routes (including built and missing-session states)

    @MainActor
    func testEveryFullScreenRouteHasACloseControlAndHidesTheTabs() throws {
        for expected in Self.fullScreens {
            let app = launch(expected)
            assertDestination(expected, in: app)
            XCTAssertFalse(app.otherElements["tabBar"].exists, "\(expected.launchName) hides the tab bar")
            let close = app.buttons["\(expected.launchName).close"]
            XCTAssertTrue(close.exists, "\(expected.launchName) has a Close control")
            XCTAssertEqual(close.label, expected.closeLabel)
            XCTAssertGreaterThanOrEqual(close.frame.width, 44, "\(expected.launchName) Close is at least 44 pt wide")
            XCTAssertGreaterThanOrEqual(close.frame.height, 44, "\(expected.launchName) Close is at least 44 pt tall")
            XCTAssertLessThan(close.frame.midX, app.frame.midX, "\(expected.launchName) Close sits at top leading")
            XCTAssertLessThan(close.frame.midY, app.frame.height * 0.2, "\(expected.launchName) Close sits at the top")
            assertHitTargets(in: app)
            try auditScreen(app)

            try tapUncovered(close, in: app)
            XCTAssertTrue(app.otherElements["tabBar"].waitForExistence(timeout: 5), "closing \(expected.launchName) returns to the tabs")
            app.terminate()
        }
    }

    @MainActor
    func testEverySheetHasACloseControlAndNamesItsTicket() throws {
        for expected in Self.sheets {
            let app = launch(expected)
            assertDestination(expected, in: app)
            let close = app.buttons["sheet.close"]
            XCTAssertTrue(close.exists, "\(expected.launchName) has a Close control")
            XCTAssertEqual(close.label, expected.closeLabel)
            XCTAssertGreaterThanOrEqual(close.frame.width, 44)
            XCTAssertGreaterThanOrEqual(close.frame.height, 44)
            // The capability page (T12) is a long scrolling sheet, audited step by step down its scroll view.
            if expected.launchName == "sheet.capabilityDetail" {
                try auditScreen(app, scrollIdentifier: "capability.scroll")
            } else {
                try auditSheet(app)
            }

            try tapUncovered(close, in: app)
            XCTAssertTrue(app.heading(expected.title).waitForNonExistence(timeout: 5), "closing \(expected.launchName) dismisses it")
            app.terminate()
        }
    }

    @MainActor
    func testEveryPushKeepsTheTabsAndGoesBack() throws {
        for expected in Self.pushes {
            let app = launch(expected)
            assertDestination(expected, in: app)
            XCTAssertTrue(app.otherElements["tabBar"].exists, "\(expected.launchName) keeps the tab bar")
            let tab = "tab.\(expected.launchName.split(separator: ".")[0])"
            XCTAssertTrue(app.buttons[tab].isSelected, "\(expected.launchName) is on its tab")
            try auditScreen(app)

            let back = expected.launchName == "sessions.matchOverview"
                ? app.buttons["matchOverview.back"] : app.navigationBars.buttons.firstMatch
            XCTAssertTrue(back.exists, "\(expected.launchName) has a Back button")
            try tapUncovered(back, in: app)
            XCTAssertTrue(app.heading(expected.title).waitForNonExistence(timeout: 5), "Back leaves \(expected.launchName)")
            app.terminate()
        }
    }

    @MainActor
    func testThePreShellHasNoTabsAndOpensTheApp() throws {
        for expected in Self.preShell {
            let app = launch(expected)
            assertDestination(expected, in: app)
            XCTAssertFalse(app.otherElements["tabBar"].exists, "\(expected.launchName) is before the shell")
            try auditScreen(app)

            // Welcome → onboarding → Home; onboarding launched directly goes Back to the shell (a profile exists).
            if expected.launchName == "welcome" {
                app.buttons["welcome.getStarted"].tap()
                XCTAssertTrue(app.heading("Make it your game").waitForExistence(timeout: 5))
                app.buttons["onboarding.continue"].tap()
                XCTAssertTrue(app.heading("How you play").waitForExistence(timeout: 5))
                app.buttons["onboarding.lookAround"].tap()
            } else {
                app.buttons["onboarding.back"].tap()
            }
            XCTAssertTrue(app.heading("Home").waitForExistence(timeout: 5), "the pre-shell opens on Home")
            XCTAssertTrue(app.otherElements["tabBar"].exists)
            app.terminate()
        }
    }

    @MainActor
    func testRecordPresentsCaptureAndClosingReturnsToRecord() {
        let app = XCUIApplication.launchJovra { $0.appearance = .light }
        app.startSinglesCapture(sessionName: "Navigation test")
        XCTAssertTrue(app.heading("Capture").waitForExistence(timeout: 5))
        XCTAssertFalse(app.otherElements["tabBar"].exists)
        app.buttons["capture.close"].tap()
        XCTAssertTrue(app.buttons["tab.record"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tab.record"].isSelected, "closing returns to the tab that presented the route")
    }

    /// The catalog deliberately uses a nonexistent session. Separately prove the built destinations
    /// through one actual fixture-camera save and the same Library actions a player uses.
    @MainActor
    func testStoredFixtureOpensBuiltReplayOverviewAndExport() throws {
        let (app, row, sessionID) = storedFixture(size: nil)

        // The default Library action remains Replay, and its exact saved session is observable.
        try tapVisible(row, in: app)
        assertSavedReplay(app, sessionID: sessionID)
        XCTAssertFalse(app.otherElements["tabBar"].exists)
        try auditScreen(app, scrollIdentifier: "replay.scroll")
        try tapUncovered(app.buttons["replay.close"], in: app)
        XCTAssertTrue(app.heading("Your sessions").waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["tab.sessions"].isSelected)

        let overview = app.buttons["library.overview.\(sessionID)"]
        try tapVisible(overview, in: app)
        XCTAssertTrue(app.heading("Match overview").waitForExistence(timeout: 10))
        let sideA = app.descendants(matching: .any)["matchOverview.side.A"]
        XCTAssertTrue(sideA.waitForExistence(timeout: 10), "The real saved match must load")
        XCTAssertTrue(sideA.label.contains("Jon"), sideA.label)
        XCTAssertTrue(app.descendants(matching: .any)["matchOverview.side.B"].label.contains("Alex"))
        XCTAssertFalse(app.descendants(matching: .any)["matchOverview.unavailable"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["placeholder.ticket"].exists)
        XCTAssertEqual(app.staticTexts["matchOverview.result"].label, "Not started. No winner.")
        XCTAssertTrue(app.buttons["matchOverview.metric.points"].exists)
        XCTAssertTrue(app.otherElements["tabBar"].exists)
        XCTAssertTrue(app.buttons["tab.sessions"].isSelected)
        try auditScreen(app)
        attachScreenshot(app, name: "t07-built-stored-overview")

        let watch = app.buttons["matchOverview.watch"]
        try tapVisible(watch, in: app)
        assertSavedReplay(app, sessionID: sessionID)
        try tapUncovered(app.buttons["replay.more"], in: app)
        let export = app.buttons["replay.menu.sessionExport"]
        XCTAssertTrue(export.waitForExistence(timeout: 5))
        try tapUncovered(export, in: app)
        XCTAssertTrue(app.heading("Clip export").waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["export.from"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["export.to"].exists)
        let create = app.buttons["export.create"]
        let ready = NSPredicate { _, _ in create.exists && create.isEnabled }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)], timeout: 15), .completed,
                       "The saved local fixture must enable the real range controls")
        XCTAssertFalse(app.descendants(matching: .any)["placeholder.ticket"].exists)
        try auditSheet(app)
        attachScreenshot(app, name: "t07-built-stored-export")
        let close = app.buttons["sheet.close"]
        XCTAssertEqual(close.label, "Close clip export")
        try tapUncovered(close, in: app)
        XCTAssertTrue(app.heading("Clip export").waitForNonExistence(timeout: 5))
        assertSavedReplay(app, sessionID: sessionID)
        try tapUncovered(app.buttons["replay.close"], in: app)
        XCTAssertTrue(app.heading("Match overview").waitForExistence(timeout: 10))
        try tapUncovered(app.buttons["matchOverview.back"], in: app)
        XCTAssertTrue(app.heading("Your sessions").waitForExistence(timeout: 10))
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Navigation keeps the saved fixture")
    }

    @MainActor
    private func storedFixture(size: ContentSize?) -> (XCUIApplication, XCUIElement, String) {
        let app = XCUIApplication.jovra(contentSize: size) {
            $0.appearance = .light
            $0.library = .fresh
            $0.recordFixtureSessionSeconds = 1
            $0.startRoute = "sessions"
        }
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        addTeardownBlock { @MainActor in app.terminate() }
        XCTAssertTrue(app.heading("Your sessions").waitForExistence(timeout: 10))
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.session.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30), "The public fixture recorder must finish saving")
        XCTAssertEqual(rows.count, 1, "The fixture has its own fresh library")
        let row = rows.firstMatch
        XCTAssertTrue(row.label.contains("Fixture recording"), row.label)
        XCTAssertTrue(row.label.contains("Sample"), "Synthetic recordings stay labelled")
        let prefix = "library.session."
        let sessionID = String(row.identifier.dropFirst(prefix.count))
        XCTAssertFalse(sessionID.isEmpty)
        return (app, row, sessionID)
    }

    /// Keep the visual dash while checking real card/detail speech and localized label bounds.
    @MainActor
    func testNoDataMetricKeepsOneSpokenLabelAndDetailsBounds() throws {
        try checkPointsDetails(size: .large, category: .large, suffix: "")
    }

    @MainActor
    func testPointsDefinitionRemainsReadableAtAX5() throws {
        try checkPointsDetails(size: .accessibility5, category: .accessibilityExtraExtraExtraLarge, suffix: "-ax5")
    }

    @MainActor
    private func checkPointsDetails(size: ContentSize, category: UIContentSizeCategory, suffix: String) throws {
        let (app, _, session) = storedFixture(size: size)
        try tapVisible(app.buttons["library.overview.\(session)"], in: app)
        XCTAssertTrue(app.heading("Match overview").waitForExistence(timeout: 10))
        let metric = app.buttons["matchOverview.metric.points"]
        XCTAssertTrue(metric.waitForExistence(timeout: 10))
        XCTAssertEqual(metric.label.components(separatedBy: "No data").count - 1, 1)
        XCTAssertFalse(metric.label.contains("—"), "The spoken value is availability, not punctuation")
        app.reveal(metric)
        let categoryTraits = UITraitCollection(preferredContentSizeCategory: category)
        let titleHeight = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: categoryTraits).lineHeight
        let valueHeight = UIFont.preferredFont(forTextStyle: .largeTitle, compatibleWith: categoryTraits).lineHeight
        XCTAssertGreaterThanOrEqual(metric.frame.height + 1, titleHeight + valueHeight,
                                    "The combined metric button must include both its title and its value")
        if UIDevice.current.userInterfaceIdiom == .pad, min(app.frame.width, app.frame.height) >= 768 {
            let next = app.buttons["matchOverview.metric.pointsWon"]
            XCTAssertTrue(next.waitForExistence(timeout: 5))
            let firstFrame = metric.frame, nextFrame = next.frame
            XCTAssertFalse(firstFrame.isEmpty || nextFrame.isEmpty || firstFrame.intersects(nextFrame))
            if category.isAccessibilityCategory {
                XCTAssertGreaterThanOrEqual(nextFrame.minY, firstFrame.maxY)
            } else {
                XCTAssertEqual(firstFrame.minY, nextFrame.minY, accuracy: 1)
                XCTAssertEqual(firstFrame.width, nextFrame.width, accuracy: 1)
                let watch = app.buttons["matchOverview.watch"].frame
                let more = app.buttons["matchOverview.breakdown"].frame
                XCTAssertEqual(firstFrame.minX, watch.minX, accuracy: 1)
                XCTAssertEqual(nextFrame.maxX, watch.maxX, accuracy: 1)
                let shots = app.buttons["matchOverview.metric.shots"]
                let serves = app.buttons["matchOverview.metric.firstServes"]
                XCTAssertTrue(shots.exists && serves.exists)
                XCTAssertGreaterThanOrEqual(serves.frame.minY, firstFrame.maxY)
                XCTAssertGreaterThanOrEqual(shots.frame.minY, nextFrame.maxY)
                XCTAssertLessThanOrEqual(max(serves.frame.maxY, shots.frame.maxY), watch.minY)
                XCTAssertTrue(next.label.contains("Jon"), next.label)
                XCTAssertTrue(serves.label.contains("Jon"), serves.label)
                XCTAssertLessThan(nextFrame.maxX, more.minX)
            }
        }
        attachScreenshot(app, name: "t22-no-data-card" + suffix)
        try tapVisible(metric, in: app)
        let details = app.scrollViews["matchOverview.metricDetails"]
        XCTAssertTrue(details.waitForExistence(timeout: 10))
        let noData = details.staticTexts.matching(NSPredicate(format: "label == %@", "No data"))
        XCTAssertTrue(noData.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(noData.count, 1, "The sizing-only label must not create a second AX entry")
        let value = noData.firstMatch
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        let pointSize = UIFont.preferredFont(forTextStyle: .largeTitle, compatibleWith: traits).pointSize
        let font = UIFont.monospacedDigitSystemFont(ofSize: pointSize, weight: .bold)
        let spokenSize = ("No data" as NSString).size(withAttributes: [.font: font])
        XCTAssertGreaterThanOrEqual(value.frame.width, spokenSize.width - 1)
        XCTAssertGreaterThanOrEqual(value.frame.height, font.lineHeight - 1)
        XCTAssertTrue(details.frame.intersection(app.frame).contains(value.frame))
        XCTAssertFalse(try statusRegions(in: app).contains { $0.intersects(value.frame) })
        let expected = "Scoring points with a known winner, excluding points after the match ended."
        let definition = details.staticTexts[expected]
        XCTAssertTrue(definition.waitForExistence(timeout: 5))
        XCTAssertEqual(definition.label, expected)
        let body = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
        let bounds = definition.frame
        XCTAssertGreaterThan(bounds.width, 0)
        XCTAssertLessThanOrEqual(bounds.width, details.frame.width)
        let text = (expected as NSString).boundingRect(
            with: CGSize(width: bounds.width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: body], context: nil)
        XCTAssertGreaterThanOrEqual(bounds.height + 1, text.height, "The complete Points definition fits at the requested size")
        XCTAssertFalse(bounds.intersects(value.frame))
        let image = XCTAttachment(screenshot: details.screenshot())
        image.name = "t22-no-data-details" + suffix
        image.lifetime = .keepAlways
        add(image)
        try auditScreen(app, scrollIdentifier: "matchOverview.metricDetails")
        try tapUncovered(app.buttons["matchOverview.metricDetails.close"], in: app)
        XCTAssertTrue(details.waitForNonExistence(timeout: 5))
    }

    // MARK: Evidence: one of each kind in light, dark and AX5

    @MainActor
    func testRepresentativePlaceholdersInLightDarkAndAX5() throws {
        let samples: [(Expected, String)] = [
            (Self.preShell[0], "welcome"),
            (Self.pushes[1], "push-match-overview"),
            (Self.fullScreens[1], "full-screen-replay"),
            (Self.sheets[0], "sheet-point-editor"),
        ]
        let variants: [(LaunchConfiguration.Appearance, ContentSize?, String)] = [
            (.light, nil, "light"), (.dark, nil, "dark"), (.light, .accessibility5, "ax5"),
        ]
        for (appearance, size, variant) in variants {
            for (expected, slug) in samples {
                let app = XCUIApplication.launchJovra(contentSize: size) {
                    $0.appearance = appearance
                    $0.library = .fresh
                    $0.startRoute = expected.launchName
                }
                assertDestination(expected, in: app)
                attachScreenshot(app, name: "t07-\(variant)-\(slug)")
                if expected.launchName.hasPrefix("sheet.") { try auditSheet(app) } else { try auditScreen(app) }
                app.terminate()
            }
        }
    }

    // MARK: Helpers

    private enum NavigationGeometryError: Error { case unavailable, unreachable }

    /// Use the shared bounded scrolling support, then refuse any partial or covered target.
    @MainActor
    private func tapVisible(_ element: XCUIElement, in app: XCUIApplication) throws {
        XCTAssertTrue(element.waitForExistence(timeout: 10))
        app.reveal(element)
        let scroll = app.scrollViews.firstMatch
        guard scroll.exists else { throw NavigationGeometryError.unavailable }
        try tapUncovered(element, in: app, viewport: scroll.frame.intersection(app.frame))
    }

    /// Fixed Replay/sheet headers are outside the scroll content. Check their actual window,
    /// including all occupied status regions, without trying to scroll their controls.
    @MainActor
    private func tapUncovered(_ element: XCUIElement, in app: XCUIApplication, viewport: CGRect? = nil) throws {
        XCTAssertTrue(element.waitForExistence(timeout: 10))
        let window = app.windows.firstMatch.frame
        let target = element.frame
        var visible = viewport ?? window
        let tabs = app.otherElements["tabBar"]
        if tabs.exists { visible.size.height = min(visible.maxY, tabs.frame.minY) - visible.minY }
        let status = try statusRegions(in: app)
        guard !target.isNull, !target.isInfinite, !target.isEmpty,
              !visible.isNull, !visible.isInfinite, !visible.isEmpty,
              window.contains(target), visible.contains(target), element.isHittable,
              !status.contains(where: { $0.intersects(target) }) else {
            XCTFail("The entire navigation control must be visible and uncovered: \(element.identifier)")
            throw NavigationGeometryError.unreachable
        }
        XCTAssertGreaterThanOrEqual(target.width, 44)
        XCTAssertGreaterThanOrEqual(target.height, 44)
        element.tap()
    }

    /// The verified MatchOverview rule: older runtimes can expose overlapping status bars.
    /// Collect occupied regions from every matching bar instead of assuming a unique bar.
    @MainActor
    private func statusRegions(in app: XCUIApplication) throws -> [CGRect] {
        let window = app.windows.firstMatch.frame
        let bars = XCUIApplication(bundleIdentifier: "com.apple.springboard").statusBars.allElementsBoundByIndex
            .filter { $0.exists && abs($0.frame.width - window.width) <= 1 && abs($0.frame.minX - window.minX) <= 1
                && abs($0.frame.minY - window.minY) <= 1 }
        guard !bars.isEmpty else {
            XCTFail("Expected a status bar matching the foreground display")
            throw NavigationGeometryError.unavailable
        }
        var nodes = try bars.map { try $0.snapshot() }
        var regions: [CGRect] = []
        while let node = nodes.popLast() {
            let rect = node.frame.intersection(window)
            guard !rect.isNull, !rect.isEmpty else { continue }
            if rect == window { nodes.append(contentsOf: node.children) }
            else { regions.append(rect) }
        }
        guard !regions.isEmpty else {
            XCTFail("The foreground display has no measurable status controls")
            throw NavigationGeometryError.unavailable
        }
        return regions
    }

    @MainActor
    private func assertSavedReplay(_ app: XCUIApplication, sessionID: String,
                                   file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.heading("Match replay").waitForExistence(timeout: 10), file: file, line: line)
        XCTAssertTrue(app.otherElements["replay.session.\(sessionID)"].waitForExistence(timeout: 10),
                      "Replay must use the exact saved session", file: file, line: line)
        XCTAssertTrue(app.buttons["playback.readout"].waitForExistence(timeout: 10), file: file, line: line)
        XCTAssertFalse(app.staticTexts["replay.error"].exists, file: file, line: line)
        XCTAssertFalse(app.descendants(matching: .any)["placeholder.ticket"].exists, file: file, line: line)
    }

    @MainActor
    private func launch(_ expected: Expected) -> XCUIApplication {
        XCUIApplication.launchJovra {
            $0.appearance = .light
            $0.library = .fresh
            $0.startRoute = expected.launchName
        }
    }

    @MainActor
    private func assertDestination(_ expected: Expected, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.heading(expected.title).waitForExistence(timeout: 8), "\(expected.launchName) shows “\(expected.title)”", file: file, line: line)
        if expected.launchName == "sessions.matchOverview" {
            XCTAssertTrue(app.descendants(matching: .any)["matchOverview.unavailable"].waitForExistence(timeout: 5),
                          "The launch session is not stored; the actual overview reports that", file: file, line: line)
            XCTAssertTrue(app.buttons["matchOverview.back"].exists)
            XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "placeholder.ticket").firstMatch.exists)
            return
        }
        if expected.launchName == "capture" {
            XCTAssertTrue(app.staticTexts["capture.kind"].exists, "Capture now renders its actual setup", file: file, line: line)
            XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "placeholder.ticket").firstMatch.exists)
            return
        }
        if expected.launchName == "welcome" || expected.launchName == "onboarding" {
            XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "placeholder.ticket").firstMatch.exists,
                           "\(expected.launchName) is the real screen (T18)", file: file, line: line)
            return
        }
        if expected.launchName == "replay" {
            XCTAssertTrue(app.staticTexts["replay.error"].waitForExistence(timeout: 5), "The launch session has no local original", file: file, line: line)
            XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "placeholder.ticket").firstMatch.exists)
            return
        }
        if expected.launchName == "processing" {
            XCTAssertTrue(app.descendants(matching: .any)["processing.missing"].waitForExistence(timeout: 5),
                          "The launch session is not stored, so processing says so", file: file, line: line)
            XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "placeholder.ticket").firstMatch.exists)
            return
        }
        if expected.launchName == "sheet.clipExport" {
            XCTAssertTrue(app.descendants(matching: .any)["export.error"].waitForExistence(timeout: 5),
                          "The launch session is not stored, so export says so", file: file, line: line)
            XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "placeholder.ticket").firstMatch.exists)
            return
        }
        if expected.launchName == "sheet.trash" {
            XCTAssertTrue(app.descendants(matching: .any)["trash.explainer"].waitForExistence(timeout: 5),
                          "Trash renders the stored library's trashed sessions", file: file, line: line)
            XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "placeholder.ticket").firstMatch.exists)
            return
        }
        if expected.launchName == "sheet.capabilityDetail" {
            XCTAssertTrue(app.descendants(matching: .any)["capability.status"].waitForExistence(timeout: 5),
                          "The capability sheet renders the registry entry", file: file, line: line)
            XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "placeholder.ticket").firstMatch.exists)
            return
        }
        let ticket = app.descendants(matching: .any).matching(identifier: "placeholder.ticket").firstMatch
        XCTAssertTrue(ticket.exists, "\(expected.launchName) shows the ticket that builds it", file: file, line: line)
        XCTAssertEqual(ticket.label, "Built in ticket \(expected.ticket)", file: file, line: line)
    }
}
