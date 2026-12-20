import XCTest

/// W1-03: a Release build never shows a placeholder. The walk taps every identified control on each tab root,
/// the Profile rows, the Home steps, Match overview and Replay (its ••• menu included), and fails as soon as any
/// screen carries `placeholder.ticket` or `placeholder.comingLater`. It also checks the entries the release plan
/// hides by name, so a hidden entry that comes back early fails here with its identifier.
///
/// It runs only against a Release build (`scripts/ios/release-reachability-test.sh`); a Debug build shows
/// placeholders on purpose. `--prove-failure` builds Release with `JOVRA_RELEASE_GATE_PROOF`, which lets the
/// Racket Vault row through, and expects this test to fail.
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
        XCTAssertFalse(app.buttons["home.nextStep.review"].exists, "Finish reviewing waits for point review (T30)")
        XCTAssertFalse(app.buttons["home.nextStep.backUp"].exists, "Back up waits for the Storage screen (T51)")
        sweep(app, tab: "home")

        // Record: singles only, no Gear or consent row, and only formats capture can score.
        select("record", in: app)
        XCTAssertTrue(app.buttons["record.mode.singlesMatch"].exists)
        for mode in ["doublesMatch", "servePractice", "strokePractice"] {
            XCTAssertFalse(app.buttons["record.mode.\(mode)"].exists, "\(mode) is not offered until capture records it")
        }
        XCTAssertFalse(app.descendants(matching: .any)["record.slot.gear"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["record.slot.consent"].exists)
        attachScreenshot(app, name: "release-record")
        let scoring = app.buttons["record.scoring"]
        app.reveal(scoring)
        scoring.tap()
        XCTAssertTrue(app.buttons["sheet.close"].waitForExistence(timeout: 5))
        let presets = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'format.preset.'")).allElementsBoundByIndex.map(\.identifier)
        XCTAssertEqual(Set(presets), ["format.preset.clubBestOf3", "format.preset.oneSet"])
        assertNoPlaceholder(app, "format sheet")
        attachScreenshot(app, name: "release-format-sheet")
        app.buttons["sheet.close"].tap()
        sweep(app, tab: "record")

        // Sessions: the library, its import screen (no archive-restore card) and Trash.
        select("sessions", in: app)
        sweep(app, tab: "sessions")
        let importButton = app.buttons["library.import"]
        app.reveal(importButton)
        importButton.tap()
        XCTAssertTrue(app.heading("Import videos").waitForExistence(timeout: 10))
        let drive = app.buttons.matching(NSPredicate(format: "identifier CONTAINS[c] 'drive' AND identifier BEGINSWITH 'import.source'")).firstMatch
        if drive.exists { drive.tap() }
        XCTAssertFalse(app.descendants(matching: .any)["import.drive.archiveSlot"].exists, "restore waits for T54 and a Drive client")
        assertNoPlaceholder(app, "import")
        returnTo("sessions", in: app)

        // Profile: only rows whose screens are real.
        select("profile", in: app)
        for row in ["racketVault", "stringJournal", "storage", "recordingRules", "settings", "diagnostics"] {
            XCTAssertFalse(app.buttons["profile.row.\(row)"].exists, "Profile › \(row) waits for its ticket")
        }
        XCTAssertTrue(app.buttons["profile.row.player"].exists)
        attachScreenshot(app, name: "release-profile")
        sweep(app, tab: "profile")
    }

    // MARK: Match overview and Replay

    @MainActor
    func testMatchOverviewAndReplayLeadOnlyToRealScreens() throws {
        let app = launch()
        select("sessions", in: app)
        let overview = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.overview.'")).firstMatch
        XCTAssertTrue(overview.waitForExistence(timeout: 15))
        app.reveal(overview)
        overview.tap()
        XCTAssertTrue(app.heading("Match overview").waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["matchOverview.side.A"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["matchOverview.review"].exists, "Review flagged points waits for point review (T30)")
        assertNoPlaceholder(app, "match overview")
        attachScreenshot(app, name: "release-match-overview")
        for id in buttonIdentifiers(in: app) where id.hasPrefix("matchOverview.") && id != "matchOverview.back" {
            let button = app.buttons[id].firstMatch
            guard button.exists, button.isEnabled else { continue }
            app.reveal(button)
            button.tap()
            settle(app)
            assertNoPlaceholder(app, "match overview › \(id)")
            dismissFocusedFlows(app)
        }

        let watch = app.buttons["matchOverview.watch"]
        app.reveal(watch)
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
            app.reveal(button)
            guard button.isHittable else { continue }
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

    /// Closes any cover or sheet, selects the tab, and pops its stack back to the root.
    @MainActor
    private func returnTo(_ tab: String, in app: XCUIApplication) {
        dismissFocusedFlows(app)
        let button = app.buttons["tab.\(tab)"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "the tab bar is back")
        button.tap()
        for _ in 0..<4 {
            let back = app.buttons.matching(NSPredicate(format: "identifier ENDSWITH '.back' OR identifier == 'BackButton'")).firstMatch
            let system = app.navigationBars.buttons.firstMatch
            if back.exists, back.isHittable { back.tap() } else if system.exists, system.isHittable { system.tap() } else { break }
            settle(app)
        }
    }

    @MainActor
    private func dismissFocusedFlows(_ app: XCUIApplication) {
        for _ in 0..<4 {
            let close = app.buttons.matching(NSPredicate(format: "identifier == 'sheet.close' OR identifier ENDSWITH '.close'")).firstMatch
            guard close.exists, close.isHittable else { return }
            close.tap()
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
