import JovraCore
import XCTest
@testable import Jovra

/// T33 (N7): rally-only playback over the original. Playing into skipped time jumps to the next clip; the last clip
/// ends playback; a chip plays its stretch once; turning it off plays everything. The player is a fake that records
/// what the model asked of it.
@MainActor
final class RallyOnlyModelTests: XCTestCase {
    /// Clips at 10–20 s and 40–50 s of a 60 s session: skipped 0–10, 20–40 and 50–60 s.
    private static let plan = RallyOnlyPlan(
        ranges: [.init(range: MediaRange(fromMs: 10_000, toMs: 20_000), durationMs: 10_000, targetIds: ["a"]),
                 .init(range: MediaRange(fromMs: 40_000, toMs: 50_000), durationMs: 10_000, targetIds: ["b"])],
        gaps: [.init(range: MediaRange(fromMs: 0, toMs: 10_000), durationMs: 10_000, label: "+0:10"),
               .init(range: MediaRange(fromMs: 20_000, toMs: 40_000), durationMs: 20_000, label: "+0:20"),
               .init(range: MediaRange(fromMs: 50_000, toMs: 60_000), durationMs: 10_000, label: "+0:10")],
        excludedTargetIds: [], keptMs: 20_000, skippedMs: 40_000, durationMs: 60_000)

    // MARK: The playhead rule

    func testPlayingIntoSkippedTimeJumpsToTheNextClip() {
        let step = RallyOnlyPlayhead.next(playheadMs: 20_010, isPlaying: true, plan: Self.plan, showing: nil)
        XCTAssertEqual(step.move, .jump(toMs: 40_000))
        XCTAssertNil(step.showing)
    }

    func testAPausedPlayheadInSkippedTimeStaysWhereThePlayerPutIt() {
        XCTAssertEqual(RallyOnlyPlayhead.next(playheadMs: 25_000, isPlaying: false, plan: Self.plan, showing: nil).move, .stay)
    }

    func testInsideAClipNothingMoves() {
        XCTAssertEqual(RallyOnlyPlayhead.next(playheadMs: 15_000, isPlaying: true, plan: Self.plan, showing: nil).move, .stay)
    }

    func testLandingAFrameShortOfTheClipDoesNotJumpAgain() {
        // A frame-accurate seek to 40,000 ms can land on the frame that starts 16 ms earlier.
        XCTAssertEqual(RallyOnlyPlayhead.next(playheadMs: 39_984, isPlaying: true, plan: Self.plan, showing: nil).move, .stay)
    }

    func testTheSkippedTailPausesPlayback() {
        XCTAssertEqual(RallyOnlyPlayhead.next(playheadMs: 50_020, isPlaying: true, plan: Self.plan, showing: nil).move, .pause)
    }

    func testAStretchBeingShownPlaysThroughThenTheChipReturns() {
        let shown = MediaRange(fromMs: 20_000, toMs: 40_000)
        let during = RallyOnlyPlayhead.next(playheadMs: 30_000, isPlaying: true, plan: Self.plan, showing: shown)
        XCTAssertEqual(during.move, .stay)
        XCTAssertEqual(during.showing, shown)
        let after = RallyOnlyPlayhead.next(playheadMs: 40_100, isPlaying: true, plan: Self.plan, showing: shown)
        XCTAssertEqual(after.move, .stay)
        XCTAssertNil(after.showing, "played once: the chip reads +0:20 again")
        let scrubbedAway = RallyOnlyPlayhead.next(playheadMs: 5_000, isPlaying: false, plan: Self.plan, showing: shown)
        XCTAssertNil(scrubbedAway.showing)
    }

    // MARK: The model

    func testTurningOnInSkippedTimeMovesToTheFirstClipAndKeepsThePlayerPaused() async {
        let (model, player) = makeModel(at: 2_000)
        await model.setOn(true)
        await model.lastMove?.value
        XCTAssertTrue(model.isOn)
        XCTAssertEqual(player.seeks, [10_000])
        XCTAssertEqual(player.plays, 0)
    }

    func testWhilePlayingTheModelSkipsAndEndsAfterTheLastClip() async {
        let (model, player) = makeModel(at: 12_000)
        await model.setOn(true)
        XCTAssertEqual(player.seeks, [], "already inside a clip")
        player.isPlayingVideo = true
        player.currentSessionMs = 20_030
        model.follow()
        await model.lastMove?.value
        XCTAssertEqual(player.seeks, [40_000])
        XCTAssertEqual(player.plays, 1, "playback carries on after the jump")
        player.currentSessionMs = 50_040
        model.follow()
        XCTAssertEqual(player.pauses, 1)
    }

    func testAChipPlaysItsStretchOnceAndReadsShowing() async throws {
        let (model, player) = makeModel(at: 12_000)
        await model.setOn(true)
        let gap = Self.plan.gaps[1]
        model.show(gap)
        await model.lastMove?.value
        XCTAssertEqual(model.showing, gap.range)
        XCTAssertEqual(player.seeks, [20_000])
        XCTAssertEqual(player.plays, 1)
        player.isPlayingVideo = true
        player.currentSessionMs = 30_000
        model.follow()
        XCTAssertEqual(player.seeks, [20_000], "the shown stretch is not skipped")
        player.currentSessionMs = 40_050
        model.follow()
        XCTAssertNil(model.showing)
    }

    func testShowAllFootageStopsSkipping() async {
        let (model, player) = makeModel(at: 12_000)
        await model.setOn(true)
        await model.setOn(false)
        player.isPlayingVideo = true
        player.currentSessionMs = 25_000
        model.follow()
        XCTAssertEqual(player.seeks, [])
        XCTAssertFalse(model.isOn)
    }

    func testANewReplayStartsOnTheFullVideo() async {
        let (model, _) = makeModel(at: 12_000)
        await model.setOn(true)
        model.attach(FakePlayer(at: 0))
        XCTAssertFalse(model.isOn, "a reopened Replay shows all footage first")
    }

    func testRollEditsAreSavedAndRebuildThePlan() async throws {
        let documents = FakeDocuments(try RallyOnlySummaryTests.demo())
        let model = RallyOnlyModel(session: SessionID(rawValue: RallyOnlySummaryTests.demoID))
        await model.open(documents: documents)
        XCTAssertEqual(model.summary?.postRollMs, 2_500)
        await model.setRolls(preRollMs: 1_500, postRollMs: 4_000)
        XCTAssertEqual(model.summary?.postRollMs, 4_000)
        XCTAssertEqual(documents.document.rallyPlayback?.postRollMs, 4_000)
        XCTAssertFalse(model.saveFailed)

        let ids = try XCTUnwrap(model.summary?.clips.map(\.id))
        await model.setIncluded(ids, false)
        XCTAssertEqual(model.summary?.canPlay, false, "select none leaves nothing to play")
        await model.setIncluded(ids, true)
        XCTAssertEqual(model.summary?.plan.ranges.count, 124)

        documents.fails = true
        await model.setRolls(preRollMs: 0, postRollMs: 0)
        XCTAssertTrue(model.saveFailed)
        XCTAssertEqual(model.summary?.postRollMs, 4_000, "a failed save changes nothing on screen")
    }

    func testOneClipsOwnRollsAreSavedForThatClipOnly() async throws {
        let documents = FakeDocuments(try RallyOnlySummaryTests.demo())
        let model = RallyOnlyModel(session: SessionID(rawValue: RallyOnlySummaryTests.demoID))
        await model.open(documents: documents)
        let first = try XCTUnwrap(model.summary?.clips.first)
        let kept = try XCTUnwrap(model.summary?.plan.keptMs)

        await model.setClipRolls(first.id, preRollMs: nil, postRollMs: 6_000)
        XCTAssertFalse(model.saveFailed)
        let saved = try XCTUnwrap(documents.document.rallyPlayback?.clips?.first { $0.targetId == first.id })
        XCTAssertEqual(saved.postRollMs, 6_000)
        XCTAssertNil(saved.preRollMs, "the side not changed keeps following the session")
        XCTAssertEqual(documents.document.rallyPlayback?.postRollMs, 2_500, "the session's post-roll is unchanged")
        XCTAssertEqual(model.summary?.clips.first?.postRollMs, 6_000)
        XCTAssertEqual(model.summary?.clips.first?.hasOwnRolls, true)
        XCTAssertEqual(model.summary?.clips.dropFirst().contains { $0.hasOwnRolls }, false)
        XCTAssertEqual(model.summary?.plan.keptMs, kept + 3_500, "point 1's clip grows from 5,514 to 9,014 ms")

        documents.fails = true
        await model.setClipRolls(first.id, preRollMs: nil, postRollMs: 6_500)
        XCTAssertTrue(model.saveFailed)
        XCTAssertEqual(model.summary?.clips.first?.postRollMs, 6_000, "a failed save changes nothing on screen")
    }

    // MARK: Helpers

    private func makeModel(at ms: Int) -> (RallyOnlyModel, FakePlayer) {
        let model = RallyOnlyModel(session: SessionID(rawValue: "s"), follows: false)
        let player = FakePlayer(at: ms)
        model.attach(player)
        model.use(plan: Self.plan)
        return (model, player)
    }
}

@MainActor
private final class FakePlayer: RallyOnlyPlayer {
    var currentSessionMs: Int
    var isPlayingVideo = false
    var seeks: [Int] = []
    var plays = 0
    var pauses = 0

    init(at ms: Int) { currentSessionMs = ms }

    func seek(toSessionMs time: Int) async {
        seeks.append(time)
        currentSessionMs = time
        isPlayingVideo = false
    }

    func playVideo() { plays += 1; isPlayingVideo = true }
    func pause() { pauses += 1; isPlayingVideo = false }
}

@MainActor
private final class FakeDocuments: RallyOnlyDocuments {
    var document: SessionDocument
    var fails = false

    init(_ document: SessionDocument) { self.document = document }

    private func edit(_ change: (SessionDocument) throws -> SessionDocument) throws -> SessionDocument {
        if fails { throw CocoaError(.fileWriteUnknown) }
        document = try change(document)
        return document
    }

    func load(_ id: SessionID) async throws -> SessionDocument { document }

    func setRallyRolls(preRollMs: Int, postRollMs: Int, for id: SessionID) async throws -> SessionDocument {
        try edit { try $0.settingRallyRolls(preRollMs: preRollMs, postRollMs: postRollMs) }
    }

    func setRallyClipRolls(targetId: String, preRollMs: Int?, postRollMs: Int?, for id: SessionID) async throws -> SessionDocument {
        try edit { try $0.settingClipRolls(targetId: targetId, preRollMs: preRollMs, postRollMs: postRollMs) }
    }

    func setRallyClipsExcluded(_ targetIds: [String], excluded: Bool, for id: SessionID) async throws -> SessionDocument {
        try edit { document in try targetIds.reduce(document) { try $0.settingClipExcluded(targetId: $1, excluded) } }
    }
}
