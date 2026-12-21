import JovraCore
import XCTest
@testable import Jovra

/// T33 (N7): what rally-only playback keeps, skips and says, from the session document alone. The demo's numbers are
/// worked from its committed points (spec/fixtures/sample/jon-vs-alex.points.csv) with spec/reference/jovra_ref/rally.py:
/// 124 points, 1.5 s / 2.5 s rolls, 22:51.7 kept of 54:00, 123 skipped stretches.
@MainActor
final class RallyOnlySummaryTests: XCTestCase {
    static let demoID = "b75c57d3-04df-5b4d-b969-32ed5cbfd97a"

    static func demo() throws -> SessionDocument {
        let content = try BundledSampleLibrary.load()
        return try XCTUnwrap(content.library.sessions.first { $0.id == demoID })
    }

    func testTheDemoKeepsEveryPointWithDefaultRollsAndSaysHowMuch() throws {
        let summary = try XCTUnwrap(RallyOnlySummary(document: Self.demo()))
        XCTAssertEqual(summary.clips.count, 124)
        XCTAssertEqual(summary.clips.first?.kind, .point(1))
        XCTAssertEqual(summary.clips.first?.id, "3a24700f-0a33-528d-8bf6-851e1b3e23b7")
        XCTAssertEqual(summary.source, .marks)
        XCTAssertEqual(summary.preRollMs, 1_500)
        XCTAssertEqual(summary.postRollMs, 2_500)
        XCTAssertEqual(summary.plan.ranges.count, 124)
        XCTAssertEqual(summary.plan.gaps.count, 123)
        XCTAssertEqual(summary.plan.keptMs, 1_371_684)
        XCTAssertEqual(summary.plan.durationMs, 3_240_000)
        XCTAssertEqual(RallyOnlyText.caption(summary.plan), "Rally only · 22 min of 54")
        XCTAssertEqual(RallyOnlyText.spokenLength(summary.plan), "22 minutes of 54")
        XCTAssertEqual(RallyOnlyText.source(summary.source), "From your marks")
        // Point 1 runs 0–3,014 ms: 0 (clamped) to 5,514 ms with its rolls.
        XCTAssertEqual(summary.clips.first?.lengthMs, 5_514)
        XCTAssertTrue(summary.clips.allSatisfy(\.isIncluded))
    }

    func testRollsAndLeftOutClipsComeFromTheDocument() throws {
        let document = try Self.demo()
            .settingRallyRolls(preRollMs: 1_500, postRollMs: 4_000)
            .settingClipExcluded(targetId: "3a24700f-0a33-528d-8bf6-851e1b3e23b7", true)
        let summary = try XCTUnwrap(RallyOnlySummary(document: document))
        XCTAssertEqual(summary.postRollMs, 4_000)
        XCTAssertEqual(summary.clips.count, 124, "a clip left out is still listed, unticked")
        XCTAssertEqual(summary.clips.first?.isIncluded, false)
        XCTAssertEqual(summary.plan.ranges.count, 123)
        XCTAssertEqual(summary.plan.excludedTargetIds, ["3a24700f-0a33-528d-8bf6-851e1b3e23b7"])
        XCTAssertEqual(summary.plan.gaps.first?.range.fromMs, 0, "point 1's time is now skipped")
    }

    func testAClipsOwnRollsComeFromTheDocumentAndTheRestFollowTheSession() throws {
        // Point 1 runs 0–3,014 ms. Its own 6 s post-roll and 0 s pre-roll make a 9,014 ms clip.
        let document = try Self.demo()
            .settingClipRolls(targetId: "3a24700f-0a33-528d-8bf6-851e1b3e23b7", preRollMs: 0, postRollMs: 6_000)
        let summary = try XCTUnwrap(RallyOnlySummary(document: document))
        let first = try XCTUnwrap(summary.clips.first)
        XCTAssertEqual(first.preRollMs, 0)
        XCTAssertEqual(first.postRollMs, 6_000)
        XCTAssertTrue(first.hasOwnRolls)
        XCTAssertEqual(first.lengthMs, 9_014)
        XCTAssertEqual(summary.postRollMs, 2_500, "the session's rolls are unchanged")
        let second = summary.clips[1]
        XCTAssertEqual(second.preRollMs, 1_500)
        XCTAssertEqual(second.postRollMs, 2_500)
        XCTAssertFalse(second.hasOwnRolls)
        XCTAssertEqual(summary.plan.ranges.first?.range, MediaRange(fromMs: 0, toMs: 9_014))
        XCTAssertEqual(RallyOnlyText.detail(first), "0:00 · 9.0s · Own timing")
        XCTAssertEqual(RallyOnlyText.clipRollTitle(first, after: false), "Before point 1")
        XCTAssertEqual(RallyOnlyText.clipRollTitle(first, after: true), "After point 1")
        XCTAssertEqual(RallyOnlyText.clipTiming(first), "Timing for point 1")
    }

    func testMarksOutsidePointsAreClipsAndMarksInsideAPointAreNot() throws {
        var document = try Self.demo()
        let mark = { (id: String, t: Int) in
            SessionMark(id: id, tMs: t, kind: .point, provenance: RecordProvenance(status: .manual, source: "user"))
        }
        // Point 1 is 0–3,014 ms and point 2 starts at 16,390 ms.
        document.marks = [mark("inside-point-1", 2_000), mark("between-points", 10_000)]
        let summary = try XCTUnwrap(RallyOnlySummary(document: document))
        XCTAssertEqual(summary.clips.count, 125)
        XCTAssertEqual(summary.clips[1], RallyOnlyClip(id: "between-points", kind: .mark, startMs: 10_000, endMs: 10_000,
                                                       lengthMs: 4_000, isIncluded: true))
        XCTAssertEqual(RallyOnlyText.clipRollTitle(summary.clips[1], after: false), "Before this mark")
        XCTAssertEqual(RallyOnlyText.clipTiming(summary.clips[1]), "Timing for this mark")
    }

    func testASessionWithNoPointsOrMarksHasNothingToPlay() throws {
        var document = try Self.demo()
        document.match?.log = []
        document.marks = nil
        XCTAssertNil(RallyOnlySummary(document: document))
        XCTAssertEqual(RallyOnlyText.unavailable, "Mark points to watch rallies only")
    }

    func testAShortSessionReadsInMinutesAndSeconds() {
        let plan = RallyOnlyPlan(ranges: [], gaps: [], excludedTargetIds: [], keptMs: 72_400, skippedMs: 107_600, durationMs: 180_000)
        XCTAssertEqual(RallyOnlyText.caption(plan), "Rally only · 1:12 of 3:00")
        XCTAssertEqual(RallyOnlyText.spokenLength(plan), "1 minute, 12 seconds of 3 minutes")
    }

    func testSkippedChipsSayHowLongAndWhatATapDoes() {
        let gap = RallyOnlyPlan.Gap(range: MediaRange(fromMs: 10_000, toMs: 52_900), durationMs: 42_900, label: "+0:42")
        XCTAssertEqual(RallyOnlyText.chip(gap, showing: false), "+0:42")
        XCTAssertEqual(RallyOnlyText.chip(gap, showing: true), "Showing 0:42")
        XCTAssertEqual(RallyOnlyText.spokenChip(gap, showing: false), "Skipped 42 seconds, show")
        XCTAssertEqual(RallyOnlyText.spokenChip(gap, showing: true), "Showing 42 seconds")
        let long = RallyOnlyPlan.Gap(range: MediaRange(fromMs: 0, toMs: 65_000), durationMs: 65_000, label: "+1:05")
        XCTAssertEqual(RallyOnlyText.spokenChip(long, showing: false), "Skipped 1 minute, 5 seconds, show")
        XCTAssertEqual(RallyOnlyText.source(.rallyFinding), "From rally finding · Needs review")
    }

    func testClipRowsNameTheirPointAndLength() {
        let point = RallyOnlyClip(id: "p", kind: .point(42), startMs: 1_103_730, endMs: 1_126_000, lengthMs: 26_270, isIncluded: true)
        XCTAssertEqual(RallyOnlyText.title(point), "Point 42")
        XCTAssertEqual(RallyOnlyText.detail(point), "18:23 · 26.3s")
        let mark = RallyOnlyClip(id: "m", kind: .mark, startMs: 10_000, endMs: 10_000, lengthMs: 4_000, isIncluded: false)
        XCTAssertEqual(RallyOnlyText.title(mark), "Mark")
        XCTAssertEqual(RallyOnlyText.roll(1_500), "1.5s")
    }
}
