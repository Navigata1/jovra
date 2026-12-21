import XCTest

/// W1-03: a Release build never shows a placeholder. The walk taps every identified control on each tab root,
/// the Profile rows, the Home steps, Match overview and Replay (its ••• menu included), and fails as soon as any
/// screen carries `placeholder.ticket` or `placeholder.comingLater`. After each sweep it also checks the entries
/// the release plan hides by name, so a hidden entry that comes back early fails here with its identifier.
///
/// The sweep runs before the by-name checks, so a leaked entry is caught first by the generic detector
/// (`assertNoPlaceholder`) on the screen it opens. That is what the proof shows: `--prove-failure` builds Release
/// with `JOVRA_RELEASE_GATE_PROOF`, which lets the Racket Vault route through (Record's Gear row and Profile's
/// Racket Vault row reappear), and `scripts/ios/release-gate-proof-check.py` accepts the run only if this
/// detector alone failed it.
///
/// It runs only against a Release build (`scripts/ios/release-reachability-test.sh`); a Debug build shows
/// placeholders on purpose.
final class ReleaseReachabilityUITests: XCTestCase {
    static let placeholderIdentifiers = ["placeholder.ticket", "placeholder.comingLater"]

    override func setUpWithError() throws {
        #if DEBUG
        throw XCTSkip("Release-configuration test: run scripts/ios/release-reachability-test.sh")
        #else
        continueAfterFailure = false
        #endif
    }

    // MARK: Tabs

    @MainActor
    func testEveryTabRootControlLeadsToARealScreen() throws {
        let app = launch()
        let tabBar = app.otherElements["tabBar"]
        XCTAssertTrue(tabBar.waitForExistence(timeout: 15))
        XCTAssertEqual(Set(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tab.'")).allElementsBoundByIndex.map(\.identifier)),
                       ["tab.home", "tab.sessions", "tab.record", "tab.profile"], "Insights waits for T48 (W4-03)")
        attachScreenshot(app, name: "release-home")

        // Home: no step that opens a placeholder.
        XCTAssertTrue(app.heading("Home").waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["home.latestSession"].waitForExistence(timeout: 15), "the sample dashboard loaded")
        sweep(app, tab: "home")
        XCTAssertFalse(app.buttons["home.nextStep.review"].exists, "Finish reviewing waits for point review (T30)")
        XCTAssertFalse(app.buttons["home.nextStep.backUp"].exists, "Back up waits for the Storage screen (T51)")

        // Record: singles only, no Gear or consent row, and only formats capture can score.
        sweep(app, tab: "record")
        XCTAssertTrue(app.buttons["record.mode.singlesMatch"].exists)
        for mode in ["doublesMatch", "servePractice", "strokePractice"] {
            XCTAssertFalse(app.buttons["record.mode.\(mode)"].exists, "\(mode) is not offered until capture records it")
        }
        XCTAssertFalse(app.descendants(matching: .any)["record.slot.gear"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["record.slot.consent"].exists)
        attachScreenshot(app, name: "release-record")
        let scoring = app.buttons["record.scoring"]
        bringIntoView(scoring, in: app)
        scoring.tap()
        XCTAssertTrue(app.buttons["sheet.close"].waitForExistence(timeout: 5))
        let presets = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'format.preset.'")).allElementsBoundByIndex.map(\.identifier)
        XCTAssertEqual(Set(presets), ["format.preset.clubBestOf3", "format.preset.oneSet"])
        assertNoPlaceholder(app, "format sheet")
        attachScreenshot(app, name: "release-format-sheet")
        app.buttons["sheet.close"].tap()

        // Sessions: the library, its import screen (no archive-restore card) and Trash.
        select("sessions", in: app)
        sweep(app, tab: "sessions")
        let importButton = app.buttons["library.import"]
        bringIntoView(importButton, in: app)
        importButton.tap()
        XCTAssertTrue(app.heading("Bring your game in").waitForExistence(timeout: 10), "Import opens")
        let drive = app.buttons.matching(NSPredicate(format: "identifier CONTAINS[c] 'drive' AND identifier BEGINSWITH 'import.source'")).firstMatch
        if drive.exists { drive.tap() }
        XCTAssertFalse(app.descendants(matching: .any)["import.drive.archiveSlot"].exists, "restore waits for T54 and a Drive client")
        assertNoPlaceholder(app, "import")
        returnTo("sessions", in: app)

        // Profile: only rows whose screens are real.
        sweep(app, tab: "profile")
        for row in ["racketVault", "stringJournal", "storage", "recordingRules", "settings", "diagnostics"] {
            XCTAssertFalse(app.buttons["profile.row.\(row)"].exists, "Profile › \(row) waits for its ticket")
        }
        XCTAssertTrue(app.buttons["profile.row.player"].exists)
        attachScreenshot(app, name: "release-profile")
    }

    // MARK: Match overview and Replay

    @MainActor
    func testMatchOverviewAndReplayLeadOnlyToRealScreens() throws {
        let app = launch()
        select("sessions", in: app)
        let overview = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.overview.'")).firstMatch
        XCTAssertTrue(overview.waitForExistence(timeout: 15))
        bringIntoView(overview, in: app)
        overview.tap()
        XCTAssertTrue(app.heading("Match overview").waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["matchOverview.side.A"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["matchOverview.review"].exists, "Review flagged points waits for point review (T30)")
        assertNoPlaceholder(app, "match overview")
        attachScreenshot(app, name: "release-match-overview")
        for id in buttonIdentifiers(in: app) where id.hasPrefix("matchOverview.") && id != "matchOverview.back" {
            let button = app.buttons[id].firstMatch
            guard button.exists, button.isEnabled else { continue }
            guard bringIntoView(button, in: app) else { return }
            button.tap()
            settle(app)
            assertNoPlaceholder(app, "match overview › \(id)")
            dismissFocusedFlows(app)
            XCTAssertTrue(app.heading("Match overview").waitForExistence(timeout: 10), "\(id) returns to Match overview")
        }

        let watch = app.buttons["matchOverview.watch"]
        bringIntoView(watch, in: app)
        watch.tap()
        XCTAssertTrue(app.buttons["replay.close"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["playback.readout"].waitForExistence(timeout: 15))
        assertNoPlaceholder(app, "replay")
        let save = app.buttons["replay.saveClip"]
        if save.waitForExistence(timeout: 5) {
            XCTAssertFalse(app.buttons["replay.editPoint"].exists, "Edit point waits for the point editor (T29)")
            attachScreenshot(app, name: "release-replay-point-card")
        }

        let more = app.buttons["replay.more"]
        revealReplayControl(more, in: app)
        more.tap()
        let export = app.buttons["replay.menu.sessionExport"]
        XCTAssertTrue(export.waitForExistence(timeout: 5))
        let entries = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'replay.menu.'")).allElementsBoundByIndex.map(\.identifier)
        XCTAssertFalse(entries.contains("replay.menu.calibration"), "Calibration waits for T23")
        XCTAssertFalse(entries.contains("replay.menu.stringBroke"), "String broke waits for T50")
        attachScreenshot(app, name: "release-replay-menu")
        for (index, id) in entries.enumerated() {
            if index > 0 {
                revealReplayControl(more, in: app)
                more.tap()
            }
            let entry = app.buttons[id]
            XCTAssertTrue(entry.waitForExistence(timeout: 5))
            entry.tap()
            settle(app)
            assertNoPlaceholder(app, "replay ••• › \(id)")
            if app.buttons["sheet.close"].exists { app.buttons["sheet.close"].tap() }
            XCTAssertTrue(app.buttons["replay.close"].waitForExistence(timeout: 10))
        }
        if save.exists {
            revealReplayControl(save, in: app)
            save.tap()
            settle(app)
            assertNoPlaceholder(app, "replay › Save clip")
            if app.buttons["sheet.close"].exists { app.buttons["sheet.close"].tap() }
        }
    }

    // MARK: Deep links

    @MainActor
    func testLinksToUnfinishedScreensAreIgnored() throws {
        let app = launch()
        XCTAssertTrue(app.otherElements["tabBar"].waitForExistence(timeout: 15))
        for link in ["jovra://record/doubles", "jovra://record/serve", "jovra://record/stroke", "jovra://share-pack/sample-jon-vs-alex"] {
            app.open(try XCTUnwrap(URL(string: link)))
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
            settle(app)
            XCTAssertFalse(app.buttons["capture.close"].exists, "\(link) must not open capture")
            XCTAssertFalse(app.buttons["sheet.close"].exists, "\(link) must not open a sheet")
            assertNoPlaceholder(app, link)
        }
        app.open(try XCTUnwrap(URL(string: "jovra://record/singles")))
        XCTAssertTrue(app.buttons["capture.close"].waitForExistence(timeout: 10), "singles recording links still open capture")
        assertNoPlaceholder(app, "jovra://record/singles")
    }

    // MARK: Helpers

    @MainActor
    private func launch() -> XCUIApplication {
        XCUIApplication.launchJovra {
            $0.appearance = .light
            $0.demo = .sample
            $0.permissions = [.camera: .authorized, .microphone: .authorized, .photosAdd: .authorized]
        }
    }

    /// Taps every identified, enabled control on the tab's root in turn, returning to the root between taps.
    @MainActor
    private func sweep(_ app: XCUIApplication, tab: String, file: StaticString = #filePath, line: UInt = #line) {
        returnTo(tab, in: app)
        assertNoPlaceholder(app, "\(tab) tab", file: file, line: line)
        let identifiers = Self.sweepable(buttonIdentifiers(in: app))
        XCTAssertFalse(identifiers.isEmpty, "the \(tab) tab has controls to walk", file: file, line: line)
        for id in identifiers {
            returnTo(tab, in: app)
            let button = app.buttons[id].firstMatch
            guard button.exists, button.isEnabled else { continue }
            guard bringIntoView(button, in: app, file: file, line: line) else { return }
            button.tap()
            settle(app)
            assertNoPlaceholder(app, "\(tab) › \(id)", file: file, line: line)
        }
        returnTo(tab, in: app)
    }

    /// The controls a sweep taps: everything identified except the tab bar, destructive and system-sheet
    /// controls, menus (walked separately) and the pre-shell; one or two of each repeated row.
    static func sweepable(_ identifiers: [String]) -> [String] {
        let skipped = ["tab.", "library.delete.", "profile.appearance", "record.microphone", "record.mode.",
                       "record.cameraAngle", "import.", "replay.", "playback.", "library.search", "library.filter",
                       "welcome.", "onboarding.", "home.demoBanner", "profile.demoBanner"]
        var perRow: [String: Int] = [:]
        return identifiers.filter { id in
            guard !id.isEmpty, !skipped.contains(where: id.hasPrefix) else { return false }
            for row in ["library.session.", "library.overview."] where id.hasPrefix(row) {
                perRow[row, default: 0] += 1
                return perRow[row]! <= 2
            }
            return true
        }
    }

    /// Scrolls the scroll view that holds `element` until the element sits wholly in the visible part of it:
    /// inside the window and above the tab bar, and hittable (not under a header). Each step is a short drag in
    /// the screen's left margin toward the element, at most half the visible height, so a drag never starts on
    /// a control and never flings. The query names the element's own scroll view: tabs and pushed screens that
    /// stay in the hierarchy carry scroll views of their own, and `scrollViews.firstMatch` can be one of those.
    @MainActor
    @discardableResult
    private func bringIntoView(_ element: XCUIElement, in app: XCUIApplication,
                               file: StaticString = #filePath, line: UInt = #line) -> Bool {
        guard element.waitForExistence(timeout: 5) else {
            XCTFail("\(element) does not exist", file: file, line: line)
            return false
        }
        let window = app.windows.firstMatch.frame
        var visible = window
        for _ in 0..<20 {
            let scroller = app.scrollViews.containing(.any, identifier: element.identifier).firstMatch
            visible = (scroller.exists ? scroller.frame : window).intersection(window)
            let tabBar = app.otherElements["tabBar"]
            if tabBar.exists, tabBar.frame.minY < visible.maxY {
                visible.size.height = max(0, tabBar.frame.minY - visible.minY)
            }
            let target = element.frame
            let inView = visible.contains(target)
                || (target.height > visible.height * 0.8 && visible.contains(CGPoint(x: target.midX, y: target.midY)))
            if inView, element.isHittable { return true }
            guard scroller.exists, visible.height >= 88 else { break }
            let offset = target.midY - visible.midY
            let distance = min(max(abs(offset), 44), visible.height * 0.5)
            let startY = visible.minY + visible.height * (offset > 0 ? 0.75 : 0.25)
            let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: visible.minX + 10, dy: startY))
            let end = start.withOffset(CGVector(dx: 0, dy: offset > 0 ? -distance : distance))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
        }
        XCTFail("\(element.identifier) at \(element.frame) cannot be brought into the visible area \(visible)",
                file: file, line: line)
        return false
    }

    @MainActor
    private func buttonIdentifiers(in app: XCUIApplication) -> [String] {
        guard let snapshot = try? app.snapshot() else { return [] }
        var result: [String] = []
        var stack = [snapshot]
        while let node = stack.popLast() {
            if node.elementType == .button, !node.identifier.isEmpty, !result.contains(node.identifier) {
                result.append(node.identifier)
            }
            stack.append(contentsOf: node.children.reversed())
        }
        return result
    }

    @MainActor
    private func select(_ tab: String, in app: XCUIApplication) {
        returnTo(tab, in: app)
    }

    /// Closes any cover, sheet or popover, selects the tab, and pops its stack back to the root. A focused
    /// screen pushed on a tab (Import, the player profile editor) hides the tab bar, so it goes back first.
    @MainActor
    private func returnTo(_ tab: String, in app: XCUIApplication) {
        dismissFocusedFlows(app)
        let button = app.buttons["tab.\(tab)"]
        for _ in 0..<4 where !button.exists {
            guard goBack(app) else { break }
        }
        XCTAssertTrue(button.waitForExistence(timeout: 10), "the tab bar is back")
        button.tap()
        for _ in 0..<4 {
            guard goBack(app) else { break }
        }
    }

    /// Taps the screen's back control, if it has one; returns whether it did.
    @MainActor
    private func goBack(_ app: XCUIApplication) -> Bool {
        let back = app.buttons.matching(NSPredicate(format: "identifier ENDSWITH '.back' OR identifier == 'BackButton'")).firstMatch
        let system = app.navigationBars.buttons.firstMatch
        if back.exists, back.isHittable {
            back.tap()
        } else if system.exists, system.isHittable {
            system.tap()
        } else {
            return false
        }
        settle(app)
        return true
    }

    /// Closes whatever a tap left on top: a cover or sheet (its Close or Done button) or a popover (a metric's
    /// definition). `capture.done` is left alone: it finishes a recording rather than closing a screen.
    @MainActor
    private func dismissFocusedFlows(_ app: XCUIApplication) {
        let closers = NSPredicate(format: "(identifier ENDSWITH '.close' OR identifier ENDSWITH '.done') AND identifier != 'capture.done'")
        for _ in 0..<5 {
            let close = app.buttons.matching(closers).firstMatch
            if close.exists, close.isHittable {
                close.tap()
                settle(app)
                continue
            }
            let popover = app.otherElements["PopoverDismissRegion"]
            guard popover.exists else { return }
            // The region spans the screen around the popover; a tap in the top margin lands outside the popover.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.12)).tap()
            settle(app)
        }
    }

    @MainActor
    private func settle(_ app: XCUIApplication) {
        _ = app.otherElements["never.present"].waitForExistence(timeout: 0.8)
    }

    @MainActor
    private func assertNoPlaceholder(_ app: XCUIApplication, _ context: String, file: StaticString = #filePath, line: UInt = #line) {
        for id in Self.placeholderIdentifiers {
            let element = app.descendants(matching: .any).matching(identifier: id).firstMatch
            if element.exists {
                attachScreenshot(app, name: "release-placeholder-found")
            }
            XCTAssertFalse(element.exists,
                           "\(context) shows a placeholder (\(id)) on “\(app.screenTitle.exists ? app.screenTitle.label : "?")”",
                           file: file, line: line)
        }
    }
}
