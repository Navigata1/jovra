import CryptoKit
import XCTest

/// T36 on the simulator, with recording fakes for Photos and Files (`JOVRA_FAKE_EXPORT_DESTINATIONS=1`, debug only):
/// a clip saved from a point to Photos makes exactly one add-only request and no other, Save original hands over the
/// original, Export data writes the golden points and stats CSVs, and the sheet and its progress state pass the
/// accessibility audit in light, dark and AX5. A large whole video asks before it goes to Photos or Files.
/// Real Photos and Files saves are device-pending.
final class ExportDestinationsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    func testSaveClipFromAPointToPhotosMakesExactlyOneAddOnlyRequest() throws {
        let app = openSaveClipFromPoint(appearance: .light)
        XCTAssertEqual(probe(app).value("photosAddRequests"), "0", "nothing is asked before the player saves")
        XCTAssertEqual(element("export.photos.note", in: app).label, "JOVRA only adds to Photos. It can't see or change your library.")

        tapRevealed(app.buttons["export.clip.photos"], in: app)
        XCTAssertTrue(waitForProbe(app) { $0.photos.count == 1 }, probeText(app))
        var state = probe(app)
        XCTAssertEqual(state.value("photosAddRequests"), "1", "exactly one add-only request")
        XCTAssertEqual(state.value("otherRequests"), "0", "no other permission is requested, Photos read access included")
        XCTAssertEqual(state.photos.first?.name, "clip.mp4")
        XCTAssertGreaterThan(state.photos.first?.bytes ?? 0, 0)
        XCTAssertTrue(element("export.notice", in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(element("export.notice", in: app).label, "Clip added to Photos.")
        attachScreenshot(app, name: "t36-light-clip-saved-to-photos")

        // A second save uses the answer already given: still one request.
        tapRevealed(app.buttons["export.clip.photos"], in: app)
        XCTAssertTrue(waitForProbe(app) { $0.photos.count == 2 }, probeText(app))
        state = probe(app)
        XCTAssertEqual(state.value("photosAddRequests"), "1")
        XCTAssertEqual(state.value("otherRequests"), "0")

        // Save original is an explicit Files action and hands over the recorded original.
        tapRevealed(app.buttons["export.original.files"], in: app)
        XCTAssertTrue(waitForProbe(app) { $0.files.count == 1 }, probeText(app))
        let original = try XCTUnwrap(probe(app).files.first)
        XCTAssertTrue(original.name.hasSuffix(".mp4") || original.name.hasSuffix(".mov"), original.name)
        XCTAssertGreaterThan(original.bytes, 100_000, "the 8 s original, not a clip")
        XCTAssertEqual(probe(app).value("photosAddRequests"), "1")

        let rows = app.descendants(matching: .any).matching(identifier: "export.history.row")
        XCTAssertGreaterThanOrEqual(rows.count, 3, "the clip kept for Photos, two Photos copies and the original are listed")
        revealReplayControl(element("export.history", in: app), in: app)
        attachScreenshot(app, name: "t36-light-export-list")
    }

    /// Whole video over the size threshold (lowered with `JOVRA_FAKE_LARGE_CLIP_BYTES`) still goes to Photos and
    /// Files: both buttons stay enabled, JOVRA asks first as the caption promises, and nothing is asked of Photos or
    /// saved before the answer.
    @MainActor
    func testALargeWholeVideoAsksThenSavesToPhotosAndFiles() throws {
        let app = openSaveClipFromPoint(appearance: .light, largeClipBytes: 1)
        tapRevealed(app.buttons["export.span.whole"], in: app)
        XCTAssertTrue(app.buttons["export.span.whole"].isSelected)
        XCTAssertTrue(element("export.large.note", in: app).exists)
        XCTAssertEqual(element("export.large.note", in: app).label, "Large clip. JOVRA asks before saving it.")
        let photos = app.buttons["export.clip.photos"]
        let files = app.buttons["export.clip.files"]
        XCTAssertTrue(photos.isEnabled, "a large whole video is never silently blocked")
        XCTAssertTrue(files.isEnabled)

        tapRevealed(photos, in: app)
        let alert = app.alerts["Large clip"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "JOVRA asks before saving a large clip to Photos")
        XCTAssertTrue(alert.buttons["Save to Photos anyway"].firstMatch.exists, "the button names where the clip goes")
        attachScreenshot(app, name: "t36-light-large-clip-photos-alert")
        XCTAssertEqual(probe(app).value("photosAddRequests"), "0", "Photos is not asked before the answer")
        alert.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        XCTAssertTrue(probe(app).photos.isEmpty, "Cancel saves nothing")

        tapRevealed(photos, in: app)
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Save to Photos anyway"].firstMatch.tap()
        XCTAssertTrue(waitForProbe(app) { $0.photos.count == 1 }, probeText(app))
        XCTAssertEqual(probe(app).value("photosAddRequests"), "1")
        XCTAssertEqual(probe(app).value("otherRequests"), "0")
        XCTAssertEqual(probe(app).photos.first?.name, "clip.mp4")
        XCTAssertTrue(element("export.notice", in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(element("export.notice", in: app).label, "Clip added to Photos.")

        tapRevealed(files, in: app)
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "and before saving it to Files")
        XCTAssertTrue(probe(app).files.isEmpty)
        alert.buttons["Save to Files anyway"].firstMatch.tap()
        XCTAssertTrue(waitForProbe(app) { $0.files.count == 1 }, probeText(app))
        XCTAssertEqual(probe(app).files.first?.name, "clip.mp4")
        XCTAssertGreaterThan(probe(app).files.first?.bytes ?? 0, 0)
    }

    @MainActor
    func testExportDataWritesTheGoldenPointsAndStatsCSVs() throws {
        let app = openSampleExport(appearance: .light)
        XCTAssertTrue(element("export.noVideo", in: app).waitForExistence(timeout: 10), "sample media is not copied, so no clip")
        XCTAssertFalse(app.buttons["export.original.files"].isEnabled)
        attachScreenshot(app, name: "t36-light-sample-sheet")
        try auditScreen(app, scrollIdentifier: "export.scroll")

        tapRevealed(app.buttons["export.data"], in: app)
        XCTAssertTrue(waitForProbe(app) { $0.files.count == 3 }, probeText(app))
        let files = probe(app).files
        XCTAssertEqual(files.map(\.name), ["jon-vs-alex.session.json", "jon-vs-alex.points.csv", "jon-vs-alex.stats.csv"])
        XCTAssertEqual(files[1].sha256, try golden("jon-vs-alex.points.csv"), "points CSV is byte-identical to the committed fixture")
        XCTAssertEqual(files[2].sha256, try golden("jon-vs-alex.stats.csv"), "stats CSV is byte-identical to the committed fixture")
        XCTAssertGreaterThan(files[0].bytes, 0)
        XCTAssertEqual(probe(app).value("photosAddRequests"), "0", "data goes to Files only")
        XCTAssertTrue(element("export.notice", in: app).waitForExistence(timeout: 10))
        revealReplayControl(element("export.history", in: app), in: app)
        attachScreenshot(app, name: "t36-light-sample-data-saved")
    }

    @MainActor
    func testDarkSampleSheetAccessibility() throws {
        let app = openSampleExport(appearance: .dark)
        XCTAssertTrue(element("export.noVideo", in: app).waitForExistence(timeout: 10))
        attachScreenshot(app, name: "t36-dark-sample-sheet")
        try auditScreen(app, scrollIdentifier: "export.scroll")
    }

    @MainActor
    func testAX5SampleSheetAccessibility() throws {
        let app = openSampleExport(appearance: .light, contentSize: .accessibility5)
        XCTAssertTrue(element("export.noVideo", in: app).waitForExistence(timeout: 10))
        attachScreenshot(app, name: "t36-ax5-sample-sheet")
        revealReplayControl(app.buttons["export.data"], in: app)
        attachScreenshot(app, name: "t36-ax5-sample-session-files")
        try auditScreen(app, scrollIdentifier: "export.scroll")
    }

    @MainActor
    func testLightProgressStateAccessibility() throws { try progressState(appearance: .light, name: "t36-light-progress") }

    @MainActor
    func testDarkProgressStateAccessibility() throws { try progressState(appearance: .dark, name: "t36-dark-progress") }

    @MainActor
    func testAX5ProgressStateAccessibility() throws {
        try progressState(appearance: .light, contentSize: .accessibility5, name: "t36-ax5-progress")
    }

    // MARK: Helpers

    /// Photos never finishes (`JOVRA_FAKE_PHOTOS_STALL=1`), so the progress line, its honest "Keep JOVRA open" copy
    /// and Stop stay on screen for the audit; Stop ends it and nothing is recorded.
    @MainActor
    private func progressState(appearance: LaunchConfiguration.Appearance, contentSize: ContentSize? = nil, name: String) throws {
        let app = openSaveClipFromPoint(appearance: appearance, contentSize: contentSize, stallPhotos: true)
        tapRevealed(app.buttons["export.original.photos"], in: app)
        let progress = element("export.progress", in: app)
        XCTAssertTrue(progress.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Adding the original to Photos. Keep JOVRA open until it's saved."].exists)
        XCTAssertFalse(app.buttons["export.create"].exists, "one save at a time: only the progress and Stop show")
        XCTAssertFalse(app.buttons["export.original.files"].exists)
        revealReplayControl(progress, in: app)
        attachScreenshot(app, name: name)
        try auditScreen(app, scrollIdentifier: "export.scroll")
        tapRevealed(app.buttons["export.stop"], in: app)
        XCTAssertTrue(progress.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["export.original.photos"].waitForExistence(timeout: 5), "the actions come back after Stop")
        XCTAssertTrue(probe(app).photos.isEmpty)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "export.history.row").count, 0, "a stopped save is not recorded")
    }

    /// Records an 8 s fixture session, adds Point 1 at 3.0–4.0 s and taps its card's Save clip (as W2-08 does).
    @MainActor
    private func openSaveClipFromPoint(appearance: LaunchConfiguration.Appearance, contentSize: ContentSize? = nil,
                                       stallPhotos: Bool = false, largeClipBytes: Int? = nil) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication.jovra(contentSize: contentSize) {
            $0.appearance = appearance; $0.library = .fresh; $0.recordFixtureSessionSeconds = 8; $0.startRoute = "sessions"
            $0.permissions = [.photosAdd: .notDetermined]
        }
        app.launchEnvironment["JOVRA_FAKE_EXPORT_DESTINATIONS"] = "1"
        if stallPhotos { app.launchEnvironment["JOVRA_FAKE_PHOTOS_STALL"] = "1" }
        if let largeClipBytes { app.launchEnvironment["JOVRA_FAKE_LARGE_CLIP_BYTES"] = String(largeClipBytes) }
        app.launch()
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
        XCTAssertTrue(saveClip.waitForExistence(timeout: 10))
        revealReplayControl(saveClip, in: app)
        saveClip.tap()
        XCTAssertTrue(element("export.from", in: app).waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["export.span.point"].isSelected, "opened from a point, the clip is the point")
        return app
    }

    /// The shipped Sample "Jon vs Alex", exported from Replay's ••• menu.
    @MainActor
    private func openSampleExport(appearance: LaunchConfiguration.Appearance, contentSize: ContentSize? = nil) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication.jovra(contentSize: contentSize) {
            $0.appearance = appearance; $0.demo = .sample; $0.startRoute = "sessions"
            $0.permissions = [.photosAdd: .notDetermined]
        }
        app.launchEnvironment["JOVRA_FAKE_EXPORT_DESTINATIONS"] = "1"
        app.launch()
        openSavedSession(named: "Jon vs Alex", in: app)
        let more = app.buttons["replay.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        let export = app.buttons["replay.menu.sessionExport"]
        XCTAssertTrue(export.waitForExistence(timeout: 5))
        export.tap()
        XCTAssertTrue(app.heading("Clip export").waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["export.data"].waitForExistence(timeout: 10))
        return app
    }

    private struct SavedFile { let name: String; let bytes: Int; let sha256: String }

    private struct ProbeState {
        let fields: [String: String]
        func value(_ key: String) -> String? { fields[key] }
        var photos: [SavedFile] { list("photos") }
        var files: [SavedFile] { list("files") }
        private func list(_ key: String) -> [SavedFile] {
            (fields[key] ?? "").split(separator: ",").compactMap { entry in
                let parts = entry.split(separator: ":").map(String.init)
                guard parts.count == 3, let bytes = Int(parts[1]) else { return nil }
                return SavedFile(name: parts[0], bytes: bytes, sha256: parts[2])
            }
        }
    }

    @MainActor
    private func probeText(_ app: XCUIApplication) -> String {
        element("harness.exportDestinations", in: app).value as? String ?? ""
    }

    @MainActor
    private func probe(_ app: XCUIApplication) -> ProbeState {
        var fields: [String: String] = [:]
        for pair in probeText(app).split(separator: ";", omittingEmptySubsequences: false) {
            guard let equals = pair.firstIndex(of: "=") else { continue }
            fields[String(pair[..<equals])] = String(pair[pair.index(after: equals)...])
        }
        return ProbeState(fields: fields)
    }

    @MainActor
    private func waitForProbe(_ app: XCUIApplication, timeout: TimeInterval = 60, _ condition: @escaping (ProbeState) -> Bool) -> Bool {
        let predicate = NSPredicate { _, _ in MainActor.assumeIsolated { condition(self.probe(app)) } }
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: timeout) == .completed
    }

    private func golden(_ name: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("spec/fixtures/sample/\(name)"))
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @MainActor
    private func tapRevealed(_ button: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(button.waitForExistence(timeout: 10), button.debugDescription)
        revealReplayControl(button, in: app)
        button.tap()
    }

    @MainActor
    private func replace(_ field: XCUIElement, with text: String, in app: XCUIApplication) {
        revealReplayControl(field, in: app); field.tap()
        let count = (field.value as? String)?.count ?? 0
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: count) + text + "\n")
    }
}
