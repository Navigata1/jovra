@preconcurrency import AVFoundation
import XCTest

/// Replay's rally timeline, from an imported recording with two rallies to a checked one. The recording is the
/// synthetic sample video with its first four seconds of sound played twice: three hits, a silence, three hits.
final class RallyTimelineUITests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("rallies-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: scratch) }

    @MainActor
    func testFindingRalliesJumpingToAHitAndCheckingOne() async throws {
        let app = try await openReplay(appearance: .light)
        let find = app.buttons["rallies.find"]
        XCTAssertTrue(find.waitForExistence(timeout: 10))
        revealReplayControl(find, in: app)
        attachScreenshot(app, name: "rallies-light-before")
        find.tap()

        let summary = app.staticTexts["rallies.summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 30))
        XCTAssertEqual(app.staticTexts["rallies.position"].label, "Rally 1 of 2")
        XCTAssertEqual(summary.label, "3 hits · 2.6s · 1.3s between hits", "hits at 0.71, 2.38 and 3.34 s")
        XCTAssertEqual(provenance(app), "Estimated value")

        // A hit moves the video to its moment: 3.34 s is frame 100 at 30 fps.
        let third = app.buttons["rallies.hit.3"]
        revealReplayControl(third, in: app)
        third.tap()
        assertReplayFrame(100, in: app)
        XCTAssertTrue(third.isSelected)
        attachScreenshot(app, name: "rallies-light-hit-3")

        // Rejecting it changes the count at once; putting it back restores it.
        let reject = app.buttons["rallies.reject"]
        revealReplayControl(reject, in: app)
        reject.tap()
        wait(for: summary, toStartWith: "2 hits · 1.7s")
        XCTAssertEqual(third.value as? String, "Not a hit")
        let putBack = app.buttons["rallies.putBack"]
        revealReplayControl(putBack, in: app)
        putBack.tap()
        wait(for: summary, toStartWith: "3 hits · 2.6s")

        revealReplayControl(reject, in: app)
        reject.tap()
        wait(for: summary, toStartWith: "2 hits · 1.7s")
        let confirm = app.buttons["rallies.confirm"]
        revealReplayControl(confirm, in: app)
        confirm.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5), "A checked rally has nothing left to confirm")
        XCTAssertEqual(provenance(app), "Reviewed value")
        attachScreenshot(app, name: "rallies-light-checked")

        // The next rally starts a second before its first hit, and is still an estimate.
        let next = app.buttons["rallies.next"]
        revealReplayControl(next, in: app)
        next.tap()
        XCTAssertEqual(app.staticTexts["rallies.position"].label, "Rally 2 of 2")
        wait(for: summary, toStartWith: "3 hits")
        XCTAssertEqual(provenance(app), "Estimated value")
        XCTAssertFalse(next.isEnabled)
    }

    @MainActor
    func testTheTimelineIsAccessibleInDark() async throws {
        let app = try await openReplay(appearance: .dark)
        find(in: app)
        attachScreenshot(app, name: "rallies-dark-found")
        try auditScreen(app, scrollIdentifier: "replay.scroll")
    }

    @MainActor
    func testTheTimelineIsAccessibleAtTheLargestText() async throws {
        let app = try await openReplay(appearance: .light, contentSize: .accessibility5)
        find(in: app)
        attachScreenshot(app, name: "rallies-light-ax5")
        // Choosing a hit brings up the buttons that act on it.
        let first = app.buttons["rallies.hit.1"]
        revealReplayControl(first, in: app)
        first.tap()
        for identifier in ["rallies.hit.1", "rallies.previous", "rallies.next", "rallies.reject", "rallies.confirm"] {
            let control = app.buttons[identifier]
            XCTAssertTrue(control.waitForExistence(timeout: 5), identifier)
            XCTAssertGreaterThanOrEqual(control.frame.width.rounded(), 44, identifier)
            XCTAssertGreaterThanOrEqual(control.frame.height.rounded(), 44, identifier)
        }
        try auditScreen(app, scrollIdentifier: "replay.scroll")
    }

    /// The gate on screen: a normal launch shows no rallies, no button and no promise of either.
    @MainActor
    func testANormalLaunchShowsNoTimeline() async throws {
        let app = try await openReplay(appearance: .light, rallies: nil)
        XCTAssertTrue(app.buttons["replay.filter.all"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.descendants(matching: .any)["rallies.section"].exists)
        XCTAssertFalse(app.buttons["rallies.find"].exists)
    }

    // MARK: Helpers

    @MainActor
    private func provenance(_ app: XCUIApplication) -> String {
        app.descendants(matching: .any).matching(identifier: "rallies.provenance").firstMatch.label
    }

    @MainActor
    private func find(in app: XCUIApplication) {
        let button = app.buttons["rallies.find"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        revealReplayControl(button, in: app)
        button.tap()
        let summary = app.staticTexts["rallies.summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 30))
        revealReplayControl(summary, in: app)
    }

    @MainActor
    private func wait(for text: XCUIElement, toStartWith prefix: String) {
        let predicate = NSPredicate(format: "label BEGINSWITH %@", prefix)
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: text)], timeout: 5),
                       .completed, "expected “\(prefix)…”, got “\(text.label)”")
    }

    @MainActor
    private func openReplay(appearance: LaunchConfiguration.Appearance, contentSize: ContentSize? = nil,
                            rallies: LaunchConfiguration.RallyTimelinePreview? = .on) async throws -> XCUIApplication {
        let recording = scratch.appendingPathComponent("Two rallies.mov")
        try await Self.writeTwoRallies(to: recording, from: try Self.sampleVideo())
        let app = XCUIApplication.launchJovra(contentSize: contentSize) {
            $0.demo = .off
            $0.appearance = appearance
            $0.library = .fresh
            $0.importSelection = [recording.path]
            $0.rallyTimeline = rallies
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

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        let scroll = app.scrollViews.firstMatch
        for _ in 0..<8 where !(element.exists && element.isHittable) { scroll.swipeUp() }
        for _ in 0..<8 where !(element.exists && element.isHittable) { scroll.swipeDown() }
    }

    private static func sampleVideo() throws -> URL {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let media = repository.appendingPathComponent(".cache/media")
        let folder = try FileManager.default.contentsOfDirectory(atPath: media.path).first { $0.hasPrefix("fixtureCamera-") }
        guard let folder else { throw XCTSkip("Render the sample video first: python3 scripts/media/render.py --set fixtureCamera") }
        return media.appendingPathComponent(folder).appendingPathComponent("fixture-camera-720p30.mp4")
    }

    /// The whole 12 s picture. Its first 4 s of sound are heard at 0 s and again at 8 s, so the second rally begins
    /// 5.4 s after the first ends.
    private nonisolated static func writeTwoRallies(to destination: URL, from source: URL) async throws {
        let asset = AVURLAsset(url: source), composition = AVMutableComposition()
        func range(_ seconds: Int64) -> CMTimeRange { CMTimeRange(start: .zero, duration: CMTime(value: seconds, timescale: 1)) }
        for (type, length, starts) in [(AVMediaType.video, Int64(12), [Int64(0)]), (.audio, 4, [0, 8])] {
            let tracks = try await asset.loadTracks(withMediaType: type)
            let track = try XCTUnwrap(composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid))
            for start in starts {
                try track.insertTimeRange(range(length), of: try XCTUnwrap(tracks.first), at: CMTime(value: start, timescale: 1))
            }
        }
        let export = try XCTUnwrap(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough))
        try await export.export(to: destination, as: .mov)
    }
}
