import AVFoundation
import JovraCore
import JovraMedia
import XCTest
@testable import Jovra

/// T33 (N7): rally-only playback plays a cut of the opened original in place of the full video. A chip plays its
/// stretch from the full video once and the cut takes over again; when one original's cut ends, playback moves to
/// the next original with a clip; turning it off plays everything. The player is a fake that records what the model
/// asked of it.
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

    // MARK: The playhead rules

    func testTurningOnInSkippedTimeGoesToTheNextClip() {
        XCTAssertEqual(RallyOnlyPlayhead.entry(playheadMs: 25_000, plan: Self.plan), 40_000)
        XCTAssertNil(RallyOnlyPlayhead.entry(playheadMs: 15_000, plan: Self.plan), "inside a clip nothing moves")
        XCTAssertNil(RallyOnlyPlayhead.entry(playheadMs: 39_984, plan: Self.plan), "a frame short of a clip is in it")
        XCTAssertNil(RallyOnlyPlayhead.entry(playheadMs: 55_000, plan: Self.plan), "after the last clip there is none")
    }

    func testAfterAnOriginalPlaybackCarriesOnFromTheNextClip() {
        XCTAssertEqual(RallyOnlyPlayhead.nextClip(from: 30_000, plan: Self.plan), 40_000)
        XCTAssertEqual(RallyOnlyPlayhead.nextClip(from: 40_020, plan: Self.plan), 40_000, "within a seek's landing of the clip")
        XCTAssertNil(RallyOnlyPlayhead.nextClip(from: 45_000, plan: Self.plan))
    }

    func testAShownStretchEndsWhenThePlayheadLeavesIt() {
        let shown = MediaRange(fromMs: 20_000, toMs: 40_000)
        XCTAssertFalse(RallyOnlyPlayhead.hasLeft(shown, playheadMs: 19_984), "a seek can land a frame short")
        XCTAssertFalse(RallyOnlyPlayhead.hasLeft(shown, playheadMs: 30_000))
        XCTAssertTrue(RallyOnlyPlayhead.hasLeft(shown, playheadMs: 39_960), "played to its end")
        XCTAssertTrue(RallyOnlyPlayhead.hasLeft(shown, playheadMs: 5_000), "scrubbed away")
    }

    // MARK: The model

    func testTurningOnPlaysACutOfTheOpenedOriginal() async {
        let (model, player) = makeModel(at: 12_000)
        player.isPlayingVideo = true
        await model.setOn(true)
        XCTAssertTrue(model.isOn)
        XCTAssertEqual(player.cutsMade, [Self.plan], "the cut comes from the session's plan")
        XCTAssertEqual(player.cutsUsed, [true], "the player plays the cut in place of the full video")
        XCTAssertEqual(player.seeks, [], "already inside a clip")
    }

    func testTurningOnInSkippedTimeMovesToTheFirstClipAndKeepsThePlayerPaused() async {
        let (model, player) = makeModel(at: 2_000)
        await model.setOn(true)
        XCTAssertTrue(model.isOn)
        XCTAssertEqual(player.seeks, [10_000])
        XCTAssertEqual(player.plays, 0)
        XCTAssertEqual(player.cutsUsed, [true])
    }

    func testShowAllFootagePlaysTheFullVideo() async {
        let (model, player) = makeModel(at: 12_000)
        await model.setOn(true)
        await model.setOn(false)
        XCTAssertFalse(model.isOn)
        XCTAssertEqual(player.cutsUsed, [true, false])
    }

    func testAChipPlaysItsStretchFromTheFullVideoOnceThenTheCutTakesOver() async throws {
        let (model, player) = makeModel(at: 12_000)
        await model.setOn(true)
        let gap = Self.plan.gaps[1]
        model.show(gap)
        await model.lastMove?.value
        XCTAssertEqual(model.showing, gap.range)
        XCTAssertEqual(player.cutsUsed, [true, false], "the stretch plays from the full video")
        XCTAssertEqual(player.seeks, [20_000])
        XCTAssertEqual(player.plays, 1)
        player.currentSessionMs = 30_000
        await model.reconcile()
        XCTAssertEqual(model.showing, gap.range)
        XCTAssertEqual(player.cutsUsed, [true, false], "the shown stretch is not skipped")
        player.currentSessionMs = 40_010
        await model.reconcile()
        XCTAssertNil(model.showing, "played once: the chip reads +0:20 again")
        XCTAssertEqual(player.cutsUsed, [true, false, true], "the cut takes over again")
        XCTAssertEqual(player.cutsMade.count, 1, "the cut is reused, not made again")
    }

    func testWhenOneOriginalsCutEndsPlaybackMovesToTheNextOriginal() async {
        let (model, player) = makeModel(at: 12_000, original: 0..<30_000)
        player.isPlayingVideo = true
        await model.setOn(true)
        player.cutEnds += 1
        player.isPlayingVideo = false
        await model.reconcile()
        await model.lastMove?.value
        XCTAssertEqual(player.seeks, [40_000], "the next clip is in the next original")
        XCTAssertEqual(player.plays, 1)
        player.open(30_000..<60_000)
        await model.reconcile()
        XCTAssertEqual(player.cutsMade.count, 2, "a cut of the newly opened original")
        XCTAssertEqual(player.cutsUsed, [true, true])
    }

    func testAfterTheLastClipPlaybackStops() async {
        let (model, player) = makeModel(at: 45_000)
        await model.setOn(true)
        player.cutEnds += 1
        await model.reconcile()
        XCTAssertEqual(player.seeks, [])
        XCTAssertEqual(player.plays, 0)
    }

    func testAnOriginalWithNoClipIsPassedOverWhilePlaying() async {
        let (model, player) = makeModel(at: 12_000, original: 0..<20_000)
        await model.setOn(true)
        // Replay opens an original that holds only skipped time, and the video is playing.
        player.open(20_000..<35_000)
        player.currentSessionMs = 21_000
        player.isPlayingVideo = true
        await model.reconcile()
        await model.lastMove?.value
        XCTAssertEqual(player.cutsUsed, [true, false], "nothing to cut here: the full video stays")
        XCTAssertEqual(player.seeks, [40_000], "on to the next clip")
        XCTAssertEqual(player.plays, 1)
    }

    func testAVideoThatCannotPlayACutKeepsRallyOnlyOff() async {
        let (model, player) = makeModel(at: 12_000)
        player.playsCuts = false
        XCTAssertFalse(model.playsCuts)
        await model.setOn(true)
        XCTAssertFalse(model.isOn)
        XCTAssertEqual(player.cutsMade, [])
    }

    func testANewReplayStartsOnTheFullVideo() async {
        let (model, _) = makeModel(at: 12_000)
        await model.setOn(true)
        model.attach(RallyOnlyFakePlayer(at: 0))
        XCTAssertFalse(model.isOn, "a reopened Replay shows all footage first")
    }

    func testEditingTheTimingWhileOnCutsTheNewPlan() async throws {
        let documents = FakeDocuments(try RallyOnlySummaryTests.demo())
        let model = RallyOnlyModel(session: SessionID(rawValue: RallyOnlySummaryTests.demoID), watches: false)
        let player = RallyOnlyFakePlayer(at: 10_000, original: 0..<3_240_000)
        model.attach(player)
        await model.open(documents: documents)
        await model.setOn(true)
        XCTAssertEqual(player.cutsMade.count, 1)
        await model.setRolls(preRollMs: 1_500, postRollMs: 4_000)
        XCTAssertEqual(player.cutsMade.count, 2)
        XCTAssertEqual(player.cutsMade.last, model.plan, "the new timing is cut at once")
        XCTAssertEqual(player.cutsUsed, [true, true])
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

    private func makeModel(at ms: Int, original: Range<Int> = 0..<60_000) -> (RallyOnlyModel, RallyOnlyFakePlayer) {
        let model = RallyOnlyModel(session: SessionID(rawValue: "s"), watches: false)
        let player = RallyOnlyFakePlayer(at: ms, original: original)
        model.attach(player)
        model.use(plan: Self.plan)
        return (model, player)
    }
}

/// Records seeks, plays and the cuts asked for. A cut exists when a clip of the plan falls in the opened original.
@MainActor
final class RallyOnlyFakePlayer: RallyOnlyPlayer {
    var currentSessionMs: Int
    var isPlayingVideo = false
    var playsCuts = true
    var openedOriginal: RallyOnlyOriginal?
    var cutEnds = 0
    var seeks: [Int] = []
    var plays = 0
    var pauses = 0
    var cutsMade: [RallyOnlyPlan] = []
    /// Each `useCut`: true for a cut, false for the full video.
    var cutsUsed: [Bool] = []

    init(at ms: Int, original: Range<Int> = 0..<60_000) {
        currentSessionMs = ms
        open(original)
    }

    func open(_ original: Range<Int>) {
        openedOriginal = RallyOnlyOriginal(id: ObjectIdentifier(NSObject()), sessionStartMs: original.lowerBound,
                                           sessionEndMs: original.upperBound)
        cutEnds = 0
    }

    func seek(toSessionMs time: Int) async {
        seeks.append(time)
        currentSessionMs = time
        isPlayingVideo = false
    }

    func playVideo() { plays += 1; isPlayingVideo = true }
    func pause() { pauses += 1; isPlayingVideo = false }

    func makeCut(_ plan: RallyOnlyPlan) async -> PlaybackProgram? {
        cutsMade.append(plan)
        guard let original = openedOriginal,
              plan.ranges.contains(where: { $0.range.fromMs < original.sessionEndMs && $0.range.toMs > original.sessionStartMs })
        else { return nil }
        return PlaybackProgram(asset: AVMutableComposition(), pieces: [])
    }

    func useCut(_ cut: PlaybackProgram?) { cutsUsed.append(cut != nil) }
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
