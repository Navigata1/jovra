import JovraCore
import XCTest
@testable import Jovra

/// The demo match's oracle is the committed fixture (spec/fixtures/sample/jon-vs-alex.points.csv and .stats.csv,
/// C15): every expected value below is a literal read from those files, not recomputed the way the index does.
@MainActor
final class ReplayPointIndexTests: XCTestCase {
    private func demo() throws -> (SessionDocument, ReplayPointIndex) {
        let content = try BundledSampleLibrary.load()
        let document = try XCTUnwrap(content.library.sessions.first { $0.id == "b75c57d3-04df-5b4d-b969-32ed5cbfd97a" })
        let timeline = try ScoringEngine.fold(ScoringInput(session: document))
        return (document, ReplayPointIndex(document: document, timeline: timeline))
    }

    func testPoint42ReadsItsSetGameServerScoreAndShotsFromTheFold() throws {
        let (_, index) = try demo()
        XCTAssertEqual(index.points.count, 124)
        let point = try XCTUnwrap(index.points.first { $0.number == 42 })
        XCTAssertEqual(point.title, "Point 42 · 8 shots")
        XCTAssertEqual(point.detail, "Set 1 · Game 8 · Alex serving · 4–3, 30–15")
        XCTAssertTrue(point.needsReview)
        XCTAssertEqual(point.winner, .b)
        XCTAssertEqual(point.startMs, 1_103_730)
        let board = try XCTUnwrap(index.scoreboard(atSessionMs: 1_105_000))
        XCTAssertEqual(board.rows.map(\.name), ["Jon", "Alex"])
        XCTAssertEqual(board.rows.map(\.games), [4, 3])
        XCTAssertEqual(board.rows.map(\.points), ["30", "15"])
        XCTAssertEqual(board.rows.map(\.isServing), [false, true])
    }

    func testRotorListsEveryPointWithTheSpokenFormat() throws {
        let (_, index) = try demo()
        let labels = index.points.map(\.spokenLabel)
        XCTAssertEqual(labels.count, 124)
        XCTAssertEqual(labels[41], "Point 42, 4–3, 30–15, Alex serving, 8 shots, Alex won, needs review")
        XCTAssertEqual(labels[0], "Point 1, 0–0, 0–0, Jon serving, 2 shots, Jon won")
    }

    func testFiltersMatchTheFixtureCountsAndExplainEmptyResults() throws {
        let (document, index) = try demo()
        XCTAssertEqual(index.points(matching: .all).count, 124)
        XCTAssertEqual(index.points(matching: .myPoints).count, 72)
        XCTAssertEqual(index.points(matching: .shortPoints).count, 108)
        XCTAssertEqual(index.points(matching: .breakPoints).count, 13)
        XCTAssertEqual(index.points(matching: .needsReview).count, 8)
        XCTAssertEqual(index.points(matching: .forehands).count, 100)
        XCTAssertEqual(index.points(matching: .serves).count, 116)
        var untagged = document
        untagged.shots = []
        let bare = ReplayPointIndex(document: untagged, timeline: try ScoringEngine.fold(ScoringInput(session: untagged)))
        XCTAssertTrue(bare.points(matching: .forehands).isEmpty)
        XCTAssertEqual(ReplayPointFilter.forehands.emptyTitle, "No tagged forehands yet")
        XCTAssertEqual(ReplayPointFilter.serves.emptyTitle, "No tagged serves yet")
    }

    func testScoreboardBetweenPointsShowsTheScoreBeforeTheNextPoint() throws {
        let (_, index) = try demo()
        let point42 = try XCTUnwrap(index.points.first { $0.number == 42 })
        let point43 = try XCTUnwrap(index.points.first { $0.number == 43 })
        let gap = try XCTUnwrap(point42.endMs) + 1
        XCTAssertLessThan(gap, try XCTUnwrap(point43.startMs))
        XCTAssertEqual(index.scoreboard(atSessionMs: gap)?.rows.map(\.points), ["30", "30"],
                       "Alex won Point 42, so before Point 43 it is 30–30 (points.csv row 43)")
        XCTAssertEqual(index.point(atSessionMs: gap)?.number, 43, "the current point is the next one")
    }

    func testEstimatedCandidatesCarryNeedsReviewAndEstimated() throws {
        let (document, _) = try demo()
        var estimated = document
        guard case .point(var first)? = estimated.match?.log.first, var outcome = first.reviewed else {
            return XCTFail("fixture starts with a point")
        }
        outcome.provenance = .estimated
        outcome.source = "model:points@1.0"
        first.detected = outcome
        first.reviewed = nil
        first.reviewState = .unreviewed
        estimated.match?.log[0] = .point(first)
        let index = ReplayPointIndex(document: estimated, timeline: try ScoringEngine.fold(ScoringInput(session: estimated)))
        let point = try XCTUnwrap(index.points.first)
        XCTAssertTrue(point.needsReview)
        XCTAssertTrue(point.isEstimated)
        XCTAssertEqual(point.provenance, .estimated)
        XCTAssertFalse(try XCTUnwrap(index.points.dropFirst().first).isEstimated)
    }
}
