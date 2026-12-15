@preconcurrency import AVFoundation
import JovraCore
import JovraMedia
import JovraVision
import XCTest
@testable import Jovra

/// The rally timeline over a real saved recording: the synthetic sample video, whose sound has eight hits at known
/// times (`fixture-camera.truth.json`).
final class RallyTimelineModelTests: XCTestCase {
    private static let hitTimesMs = [710, 2_380, 3_340, 4_700, 6_100, 7_330, 8_890, 10_460]
    private var root: URL!

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("JOVRA-rallies-\(UUID().uuidString)")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    @MainActor
    func testListeningFindsTheHitsThatWerePlayedAndKeepsThem() async throws {
        let (library, session) = try await importedFixture()
        let model = RallyTimelineModel()
        await model.open(library: library, session: session)
        XCTAssertEqual(model.state, .ready, "nothing is listened to before the player asks")

        model.listen()
        try await wait(for: model) { $0.timeline != nil }
        let timeline = try XCTUnwrap(model.timeline)
        XCTAssertEqual(timeline.rallies.count, 1)
        XCTAssertEqual(timeline.hitCount, Self.hitTimesMs.count)
        for (found, played) in zip(timeline.rallies[0].hits, Self.hitTimesMs) {
            XCTAssertEqual(found.tMs, played, accuracy: 10)
        }
        XCTAssertEqual(timeline.rallies[0].provenance, .estimated)

        let reopened = RallyTimelineModel()
        await reopened.open(library: library, session: session)
        XCTAssertEqual(reopened.timeline, timeline, "the saved result opens without listening again")
    }

    @MainActor
    func testVerdictsChangeTheNumbersAndSurviveClosingAndListeningAgain() async throws {
        let (library, session) = try await importedFixture()
        let model = RallyTimelineModel()
        await model.open(library: library, session: session)
        model.listen()
        try await wait(for: model) { $0.timeline != nil }
        let last = try XCTUnwrap(model.timeline?.rallies.first?.hits.last)

        await model.decide(.rejected, for: [last])
        XCTAssertEqual(model.timeline?.hitCount, 7)
        await model.confirm(try XCTUnwrap(model.timeline?.rallies.first))
        let checked = try XCTUnwrap(model.timeline?.rallies.first)
        XCTAssertEqual(checked.provenance, .reviewed)
        XCTAssertEqual(checked.hits.last?.verdict, .rejected, "confirming the rally keeps what the player rejected")
        XCTAssertFalse(model.saveFailed)

        model.close()
        // Lose the analysis, as a new method version would replace it.
        let analysis = await library.analysisFolder(session)
        try FileManager.default.removeItem(at: analysis)
        let again = RallyTimelineModel()
        await again.open(library: library, session: session)
        XCTAssertEqual(again.state, .ready)
        again.listen()
        try await wait(for: again) { $0.timeline != nil }
        XCTAssertEqual(again.timeline?.rallies.first, checked)

        await again.decide(nil, for: [try XCTUnwrap(again.timeline?.rallies.first?.hits.last)])
        XCTAssertEqual(again.timeline?.hitCount, 8, "put back")
        XCTAssertEqual(again.timeline?.rallies.first?.provenance, .estimated)
    }

    @MainActor
    func testDecidingLeavesTheSessionAndTheRecordingUntouched() async throws {
        let (library, session) = try await importedFixture()
        let before = try await library.load(session)
        let original = try await library.fileURL(session, relativePath: before.recording.segments[0].file.path)
        let bytes = try Data(contentsOf: original)
        let model = RallyTimelineModel()
        await model.open(library: library, session: session)
        model.listen()
        try await wait(for: model) { $0.timeline != nil }
        await model.confirm(try XCTUnwrap(model.timeline?.rallies.first))
        let after = try await library.load(session)
        XCTAssertEqual(after, before, "no point, event or statistic is written from an unproven detector")
        XCTAssertEqual(try Data(contentsOf: original), bytes)
    }

    @MainActor
    func testASessionWithoutARecordingFailsAndCanBeTriedAgain() async throws {
        let library = try LocalCaptureLibrary(root: root)
        let session = try await library.createCapture(ReplayFixtures.seed(), mode: .simulatorFixture)
        let model = RallyTimelineModel()
        await model.open(library: library, session: session)
        model.listen()
        try await wait(for: model) { $0.state == .failed }
        model.listen()
        try await wait(for: model) { $0.state == .failed }
    }

    /// The analysis folder is shared with every other stage, so a retry may only touch its own work.
    @MainActor
    func testTryingAgainKeepsWhatOtherStagesSaved() async throws {
        let (library, session) = try await importedFixture()
        let document = try await library.load(session)
        let original = try await library.fileURL(session, relativePath: document.recording.segments[0].file.path)
        let folder = await library.analysisFolder(session)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let other = folder.appendingPathComponent("fixture.other.output.json")
        try Data("{}".utf8).write(to: other)
        let bytes = try Data(contentsOf: original)
        try Data("not a video".utf8).write(to: original)

        let model = RallyTimelineModel()
        await model.open(library: library, session: session)
        model.listen()
        try await wait(for: model) { $0.state == .failed }
        try bytes.write(to: original)
        model.listen()
        try await wait(for: model) { $0.timeline != nil }
        XCTAssertEqual(model.timeline?.hitCount, Self.hitTimesMs.count)
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path), "another stage's finished work was deleted")
    }

    /// The benchmark reads sound one way and the app another. Both must hear the same thing at the same time, also
    /// when the sound starts late and stops for a while.
    @MainActor
    func testTheAppHearsWhatTheBenchmarkHears() async throws {
        let broken = try await remixedFixture(soundAt: [1, 7])
        defer { try? FileManager.default.removeItem(at: broken) }
        let library = try LocalCaptureLibrary(root: root)
        let session = try await library.importFile(broken, playerName: "Player A")
        let model = RallyTimelineModel()
        await model.open(library: library, session: session)
        model.listen()
        try await wait(for: model) { $0.timeline != nil }
        let app = try XCTUnwrap(model.timeline).rallies.flatMap(\.hits).map(\.tMs)
        let heard = try await HitDetector.onsets(in: broken)
        let benchmark = HitDetector.hits(among: try XCTUnwrap(heard)).map { Int((Double($0.timeUs) / 1_000).rounded()) }
        XCTAssertEqual(app, benchmark)
        XCTAssertEqual(app.count, 6)
        for (found, played) in zip(app, [1_710, 3_380, 4_340, 7_710, 9_380, 10_340]) { XCTAssertEqual(found, played, accuracy: 10) }
    }

    /// With a low battery nothing is read until the phone is charging, so the screen has to say why.
    @MainActor
    func testALowBatteryIsSaidAndListeningGoesOnAfterwards() async throws {
        let (library, session) = try await importedFixture()
        let battery = SwitchedBudget()
        let model = RallyTimelineModel(budget: battery)
        await model.open(library: library, session: session)
        model.listen()
        try await wait(for: model) { $0.hold == .lowBattery }
        XCTAssertEqual(model.state, .listening(0))
        battery.plugIn()
        try await wait(for: model) { $0.timeline != nil }
        XCTAssertNil(model.hold)
    }

    @MainActor
    func testARecordingWithoutSoundSaysSo() async throws {
        let silent = try await remixedFixture(soundAt: [])
        defer { try? FileManager.default.removeItem(at: silent) }
        let library = try LocalCaptureLibrary(root: root)
        let session = try await library.importFile(silent, playerName: "Player A")
        let model = RallyTimelineModel()
        await model.open(library: library, session: session)
        model.listen()
        try await wait(for: model) { $0.state == .noSound }
    }

    @MainActor
    func testTheSelectionFollowsThePlayheadAndAnExactSeek() async throws {
        let (library, session) = try await importedFixture()
        let model = RallyTimelineModel()
        await model.open(library: library, session: session)
        model.listen()
        try await wait(for: model) { $0.timeline != nil }
        let hits = try XCTUnwrap(model.timeline?.rallies.first?.hits)
        model.follow(hits[2].tMs + 400)
        XCTAssertEqual(model.selectedHitID, hits[2].id)
        // A seek to a hit shows the frame it falls in, which starts up to 1/24 s earlier.
        model.select(hits[4])
        model.follow(hits[4].tMs - 41)
        XCTAssertEqual(model.selectedHitID, hits[4].id)
        XCTAssertNil(model.rally(offset: 1))
        XCTAssertNil(model.rally(offset: -1))
    }

    @MainActor
    func testClosingWhileListeningStopsAndShowsNothingLate() async throws {
        let (library, session) = try await importedFixture()
        let model = RallyTimelineModel()
        await model.open(library: library, session: session)
        model.listen()
        model.close()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(model.state, .loading)
    }

    func testDeletingASessionForGoodDeletesItsAnalysisAndVerdicts() async throws {
        let library = try LocalCaptureLibrary(root: root)
        for purge in [true, false] {
            let session = try await library.createCapture(ReplayFixtures.seed(), mode: .simulatorFixture)
            let analysis = await library.analysisFolder(session), reviews = await library.hitReviewFile(session)
            XCTAssertFalse(reviews.path.hasPrefix(analysis.path), "a new analysis run empties the analysis folder")
            for folder in [analysis, reviews.deletingLastPathComponent()] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            try Data("{}".utf8).write(to: reviews)
            if purge {
                try await library.trash(session)
                XCTAssertTrue(FileManager.default.fileExists(atPath: reviews.path), "Trash can be undone, so it keeps everything")
                try await library.purge(session)
            } else {
                try await library.deleteCapture(session)
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: analysis.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: reviews.path))
        }
    }

    /// The gate: off in the shipped registry, whatever else is launched; on only for testing or after promotion.
    func testTheTimelineIsOffUntilHitDetectionPassesItsGate() throws {
        var registry = try CapabilityRegistry.bundled()
        XCTAssertFalse(RallyTimelineAvailability.isOn(registry: registry, launch: LaunchConfiguration()))
        XCTAssertFalse(RallyTimelineAvailability.isOn(registry: nil, launch: LaunchConfiguration()))
        var testing = LaunchConfiguration()
        testing.rallyTimeline = .on
        XCTAssertTrue(RallyTimelineAvailability.isOn(registry: registry, launch: testing))
        let index = try XCTUnwrap(registry.capabilities.firstIndex { $0.id == HitDetector.capabilityID })
        registry.capabilities[index].status = .estimated
        XCTAssertTrue(RallyTimelineAvailability.isOn(registry: registry, launch: LaunchConfiguration()))
    }

    // MARK: Helpers

    @MainActor
    private func wait(for model: RallyTimelineModel, until done: (RallyTimelineModel) -> Bool) async throws {
        for _ in 0..<600 where !done(model) { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(done(model), "state: \(model.state)")
    }

    @MainActor
    private func importedFixture() async throws -> (LocalCaptureLibrary, SessionID) {
        let library = try LocalCaptureLibrary(root: root)
        let source = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        return (library, try await library.importFile(source, playerName: "Player A"))
    }

    /// The sample video's whole picture, with its first 4 s of sound heard at each of `soundAt` (seconds).
    @MainActor
    private func remixedFixture(soundAt starts: [Int64]) async throws -> URL {
        let source = AVURLAsset(url: try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4")))
        let composition = AVMutableComposition()
        for (type, seconds, places) in [(AVMediaType.video, Int64(12), [Int64(0)]), (.audio, 4, starts)] where !places.isEmpty {
            let tracks = try await source.loadTracks(withMediaType: type)
            let track = try XCTUnwrap(composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid))
            for place in places {
                try track.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(value: seconds, timescale: 1)),
                                          of: try XCTUnwrap(tracks.first), at: CMTime(value: place, timescale: 1))
            }
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        let export = try XCTUnwrap(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough))
        try await export.export(to: file, as: .mov)
        return file
    }
}

/// A low battery until it is plugged in.
private final class SwitchedBudget: AnalysisBudget, @unchecked Sendable {
    private let lock = NSLock()
    private var isLow = true
    func plugIn() { lock.withLock { isLow = false } }
    func pause() async -> AnalysisPause? { lock.withLock { isLow } ? .lowBattery : nil }
}
