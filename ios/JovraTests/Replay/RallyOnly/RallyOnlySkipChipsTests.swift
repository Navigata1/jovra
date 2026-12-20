import JovraCore
import XCTest
@testable import Jovra

/// T33: the timeline decoration rally-only playback registers, and how its chips share the row.
@MainActor
final class RallyOnlySkipChipsTests: XCTestCase {
    private let session = SessionID(rawValue: "chips")
    private let plan = RallyOnlyPlan(
        ranges: [.init(range: MediaRange(fromMs: 10_000, toMs: 20_000), durationMs: 10_000, targetIds: ["a"])],
        gaps: [.init(range: MediaRange(fromMs: 0, toMs: 10_000), durationMs: 10_000, label: "+0:10"),
               .init(range: MediaRange(fromMs: 20_000, toMs: 62_000), durationMs: 42_000, label: "+0:42")],
        excludedTargetIds: [], keptMs: 10_000, skippedMs: 52_000, durationMs: 62_000)

    private func context(at ms: Int) -> ReplayContext {
        ReplayContext(session: session, time: ReplayContext.time(sessionMs: ms), point: nil, isSample: true)
    }

    func testOffMeansNoDecorations() {
        let model = RallyOnlyModel(session: session, follows: false)
        model.use(plan: plan)
        XCTAssertEqual(RallyOnlySkipChips(model: { _ in model }).items(for: context(at: 0), durationMs: 62_000), [])
    }

    func testOnShowsABandAndAChipForEachSkippedStretch() async throws {
        let model = RallyOnlyModel(session: session, follows: false)
        let player = StillPlayer()
        model.attach(player)
        model.use(plan: plan)
        await model.setOn(true)
        let items = RallyOnlySkipChips(model: { _ in model }).items(for: context(at: 15_000), durationMs: 62_000)
        XCTAssertEqual(items.filter { $0.kind == .skipped }.map(\.startMs), [0, 20_000])
        let chips = items.filter { $0.action != nil }
        XCTAssertEqual(chips.map(\.kind), [.chip("+0:10"), .chip("+0:42")])
        XCTAssertEqual(chips.map(\.accessibilityLabel), ["Skipped 10 seconds, show", "Skipped 42 seconds, show"])
        XCTAssertEqual(chips.map(\.priority), [5_000, 5_000], "both stretches are 5 s from the playhead")

        try XCTUnwrap(chips.last?.action).perform()
        await model.lastMove?.value
        XCTAssertEqual(player.seeks, [20_000])
        let showing = RallyOnlySkipChips(model: { _ in model }).items(for: context(at: 20_000), durationMs: 62_000)
            .filter { $0.action != nil }
        XCTAssertEqual(showing.last?.kind, .chip("Showing 0:42"))
        XCTAssertEqual(showing.last?.accessibilityLabel, "Showing 42 seconds")
        XCTAssertEqual(showing.last?.priority, -1, "the chip that is playing always keeps its place")
        XCTAssertTrue(showing.last?.isActive == true)
    }

    func testChipsThatWouldOverlapGiveWayToHigherPriority() {
        let item = { (id: String, priority: Int) in
            ReplayTimelineDecorationItem(id: id, kind: .chip(id), startMs: 0, endMs: 0, priority: priority)
        }
        let items = [item("far", 9), item("near", 1), item("clash", 2), item("edge", 3)]
        let placed = ReplayTimelineChipPlacement.place(
            items, centres: ["far": 340, "near": 100, "clash": 120, "edge": 395],
            widths: ["far": 50, "near": 50, "clash": 50, "edge": 50], rowWidth: 400, spacing: 4)
        XCTAssertEqual(placed.map(\.id), ["near", "edge"], "clash overlaps near; far overlaps edge, which ranks higher")
        XCTAssertEqual(placed.last?.x, 350, "a chip at the end of the row is pulled inside it")
    }
}

@MainActor
private final class StillPlayer: RallyOnlyPlayer {
    var currentSessionMs = 15_000
    var isPlayingVideo = false
    var seeks: [Int] = []
    func seek(toSessionMs time: Int) async { seeks.append(time); currentSessionMs = time }
    func playVideo() { isPlayingVideo = true }
    func pause() { isPlayingVideo = false }
}
