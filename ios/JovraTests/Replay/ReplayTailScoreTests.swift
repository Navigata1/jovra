import Foundation
import JovraCore
import XCTest
@testable import Jovra

/// Stored archive metadata locates the score without requiring a playable original.
@MainActor final class ReplayTailScoreTests: XCTestCase {
    func testBoundariesAndCorrectionAdvanceTheTailButKeepBeforePointRows() async throws {
        let (root, store, id, events) = try await stored([.a, .a])
        defer { try? FileManager.default.removeItem(at: root) }
        let before = try await index(store, id)
        for time in [999, 1_000, 2_000] {
            XCTAssertEqual(before.scoreboard(atSessionMs: time)?.rows.map(\.points), ["0", "0"])
        }
        for time in [2_001, 3_000, 4_000] {
            XCTAssertEqual(before.scoreboard(atSessionMs: time)?.rows.map(\.points), ["15", "0"])
        }
        XCTAssertEqual(before.scoreboard(atSessionMs: 4_001)?.rows.map(\.points), ["30", "0"])
        XCTAssertEqual(before.scoreboard(before: before.points[1])?.rows.map(\.points), ["15", "0"])
        _ = try await store.correctReviewedWinner(pointID: events[0].id, winner: .b, for: id.rawValue)
        let after = try await index(store, id)
        XCTAssertEqual(after.scoreboard(atSessionMs: 3_500)?.rows.map(\.points), ["0", "15"])
        XCTAssertEqual(after.scoreboard(atSessionMs: 4_001)?.rows.map(\.points), ["15", "15"])
        let document = try await store.load(id.rawValue)
        XCTAssertEqual(document.match?.log.count, 3)
        XCTAssertEqual(document.match?.log.first, .point(events[0]))
    }

    func testGameBoundaryUsesTheNextFoldedServerAndResetPointCall() async throws {
        let (root, store, id, _) = try await stored(Array(repeating: .a, count: 4))
        defer { try? FileManager.default.removeItem(at: root) }
        let value = try await index(store, id)
        let board = try XCTUnwrap(value.scoreboard(atSessionMs: 8_001))
        XCTAssertEqual(board.rows.map(\.games), [1, 0])
        XCTAssertEqual(board.rows.map(\.points), ["0", "0"])
        XCTAssertEqual(board.rows.map(\.isServing), [false, true])
    }

    func testCompletedMatchUsesTheFinalFoldWithoutAnActiveServerOrPointCall() async throws {
        let (root, store, id, _) = try await stored(Array(repeating: .a, count: 24))
        defer { try? FileManager.default.removeItem(at: root) }
        let value = try await index(store, id)
        let board = try XCTUnwrap(value.scoreboard(atSessionMs: 48_001))
        XCTAssertEqual(board.rows.map(\.games), [6, 0])
        XCTAssertEqual(board.rows.map(\.points), ["—", "—"])
        XCTAssertFalse(board.rows.contains(where: \.isServing))
        XCTAssertEqual(board.finalResult?.scoreline, "6-0")
        XCTAssertEqual(board.finalResult?.winnerName, "Jon")
    }

    func testTerminalOutcomeUsesTheFoldedWinnerAndSuffixWithoutServing() async throws {
        for (type, suffix) in [(SessionEndEventType.retirement, "ret."), (.default, "def.")] {
            let (root, store, id, events) = try await stored([.a])
            defer { try? FileManager.default.removeItem(at: root) }
            var document = try await store.load(id.rawValue)
            document.id = UUID().uuidString
            document.match?.log.append(.retirement(.init(id: "ended", seq: events[0].seq + 1,
                type: type, player: "a", tMs: 3_000)))
            try await store.create(document)
            let value = try await index(store, SessionID(rawValue: document.id))
            let board = try XCTUnwrap(value.scoreboard(atSessionMs: 4_000))
            XCTAssertEqual(board.finalResult?.winnerName, "Alex")
            XCTAssertTrue(try XCTUnwrap(board.finalResult?.scoreline).hasSuffix(suffix))
            XCTAssertFalse(board.rows.contains(where: \.isServing))
            XCTAssertTrue(board.rows.allSatisfy { $0.points == "—" })
            XCTAssertEqual(value.scoreboard(before: value.points[0])?.rows.map(\.points), ["0", "0"])
        }
    }

    func testEmptyAndProvisionalTailsDoNotInventAFinalScore() async throws {
        let (root, store, id, _) = try await stored([])
        defer { try? FileManager.default.removeItem(at: root) }
        let empty = try await index(store, id)
        XCTAssertNil(empty.scoreboard(atSessionMs: 5_001))
        let first = try await store.appendReviewedPoint(winner: .a, startMs: 1_000, endMs: 2_000, for: id.rawValue)
        var document = try await store.load(id.rawValue)
        document.id = UUID().uuidString
        document.match?.log.append(.point(.init(id: "unknown", seq: first.seq + 1,
            tStartMs: 4_000, tEndMs: 5_000,
            detected: .init(winner: .unknown, endType: .unknown, provenance: .manual, source: "user"),
            reviewState: .needsReview)))
        try await store.create(document)
        let provisional = try await index(store, SessionID(rawValue: document.id))
        XCTAssertEqual(provisional.scoreboard(atSessionMs: 4_500)?.rows.map(\.points), ["15", "0"])
        XCTAssertNil(provisional.scoreboard(atSessionMs: 5_001))
    }

    func testSeekingToKnownStartWithoutEndKeepsItsPointAndScore() async throws {
        let (root, store, id, _) = try await stored([.a, .b, .a])
        defer { try? FileManager.default.removeItem(at: root) }
        var document = try await store.load(id.rawValue)
        document.id = UUID().uuidString
        guard case .point(var point)? = document.match?.log[1] else { return XCTFail("Missing saved point") }
        point.tEndMs = nil
        document.match?.log[1] = .point(point)
        try await store.create(document)
        let value = try await index(store, SessionID(rawValue: document.id))
        XCTAssertEqual(value.point(atSessionMs: 3000)?.id, point.id)
        XCTAssertEqual(value.scoreboard(atSessionMs: 3000)?.rows.map(\.points), ["15", "0"])
        XCTAssertEqual(value.point(atSessionMs: 5000)?.number, 3)
    }

    func testMixedTimingKeepsContainingPointsAndExplicitUntimedRowsButAdvancesKnownTail() async throws {
        let (root, store, id, _) = try await stored([.a, .b, .a])
        defer { try? FileManager.default.removeItem(at: root) }
        var document = try await store.load(id.rawValue)
        document.id = UUID().uuidString
        if case .point(var point)? = document.match?.log[1] {
            point.tStartMs = nil; point.tEndMs = nil
            document.match?.log[1] = .point(point)
        } else { return XCTFail("second real saved event is a point") }
        try await store.create(document)
        let value = try await index(store, SessionID(rawValue: document.id))
        let untimed = value.points[1].id
        for time in [5_000, 5_500, 6_000] {
            XCTAssertEqual(value.scoreboard(atSessionMs: time, selectedPointID: untimed)?.rows.map(\.points), ["15", "15"])
        }
        for selected in [nil, value.points[2].id] {
            XCTAssertEqual(value.scoreboard(atSessionMs: 6_001, selectedPointID: selected)?.rows.map(\.points), ["30", "15"])
        }
        XCTAssertEqual(value.scoreboard(atSessionMs: 6_001, selectedPointID: untimed)?.rows.map(\.points), ["15", "0"])
        document.id = UUID().uuidString
        if case .point(var point)? = document.match?.log[2] {
            point.tStartMs = nil; point.tEndMs = nil
            document.match?.log[2] = .point(point)
        } else { return XCTFail("last real saved event is a point") }
        try await store.create(document)
        let unknownTail = try await index(store, SessionID(rawValue: document.id))
        XCTAssertNil(unknownTail.scoreboard(atSessionMs: 6_001))
        XCTAssertEqual(unknownTail.scoreboard(atSessionMs: 6_001, selectedPointID: unknownTail.points[2].id)?.rows.map(\.points), ["15", "15"])
    }

    func testUntimedManualSelectionKeepsItsBeforePointRows() async throws {
        let (root, store, id, _) = try await stored([.a, .a])
        defer { try? FileManager.default.removeItem(at: root) }
        var document = try await store.load(id.rawValue)
        document.id = UUID().uuidString
        let untimed: [SessionLogEvent] = (document.match?.log ?? []).map { event -> SessionLogEvent in
            guard case .point(var point) = event else { return event }
            point.tStartMs = nil; point.tEndMs = nil
            return .point(point)
        }
        document.match?.log = untimed
        try await store.create(document)
        let value = try await index(store, SessionID(rawValue: document.id))
        XCTAssertEqual(value.scoreboard(before: value.points[0])?.rows.map(\.points), ["0", "0"])
        XCTAssertEqual(value.scoreboard(before: value.points[1])?.rows.map(\.points), ["15", "0"])
        XCTAssertEqual(value.scoreboard(atSessionMs: 40_000, selectedPointID: value.points[0].id)?.rows.map(\.points), ["0", "0"])
        XCTAssertEqual(value.scoreboard(atSessionMs: 40_000, selectedPointID: value.points[1].id)?.rows.map(\.points), ["15", "0"])
        XCTAssertNil(value.scoreboard(atSessionMs: 40_000))
    }

    private func stored(_ winners: [Side]) async throws -> (URL, SessionStore, SessionID, [SessionPointEvent]) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try SessionStore(root: root)
        let id = SessionID(rawValue: UUID().uuidString)
        try await store.create(ReplayFixtures.archiveOnlySession(id: id))
        var events: [SessionPointEvent] = []
        for (offset, winner) in winners.enumerated() {
            events.append(try await store.appendReviewedPoint(winner: winner,
                startMs: 1_000 + offset * 2_000, endMs: 2_000 + offset * 2_000, for: id.rawValue))
        }
        return (root, store, id, events)
    }
    private func index(_ store: SessionStore, _ id: SessionID) async throws -> ReplayPointIndex {
        let document = try await store.load(id.rawValue)
        return ReplayPointIndex(document: document, timeline: try ScoringEngine.fold(ScoringInput(session: document)))
    }
}
