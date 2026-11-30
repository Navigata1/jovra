import Foundation
import JovraCore
import JovraVision
import XCTest
@testable import Jovra

/// #30's fixture uses the real PointCandidate converter, not a relabelled manual point.
@MainActor final class ReplayEstimatedCandidateTests: XCTestCase {
    func testActualPointCandidateBridgeSurvivesSaveReopenAndTheReplayFoldWithoutPromotion() async throws {
        let (root, id) = try await ReplayEstimatedFixture.make()
        defer { try? FileManager.default.removeItem(at: root) }
        let reopened = try SessionStore(root: root)
        let document = try await reopened.load(id.rawValue)
        let timeline = try ScoringEngine.fold(ScoringInput(session: document))
        let index = ReplayPointIndex(document: document, timeline: timeline)
        XCTAssertEqual(index.points.count, 1)
        let point = try XCTUnwrap(index.points.first)
        XCTAssertTrue(point.isEstimated)
        XCTAssertTrue(point.needsReview)
        XCTAssertEqual(point.provenance, .estimated)
        XCTAssertEqual(point.winner, .b)
        XCTAssertEqual(index.points(matching: .needsReview).map(\.id), [point.id])
        XCTAssertTrue(point.spokenLabel.contains("needs review"))
        guard case .point(let event)? = document.match?.log.first else { return XCTFail("stored real point suggestion") }
        XCTAssertNil(event.reviewed)
        XCTAssertEqual(event.reviewState, .needsReview)
        XCTAssertEqual(event.detected?.source, "model:fixture.replay-points@1.0.0")
        XCTAssertEqual(event.detected?.confidence, Decimal(string: "0.75"))
        XCTAssertEqual(event.tStartMs, 1_000)
        XCTAssertEqual(event.tEndMs, 2_000)
        let rerun = try SessionSuggestions.pointEvents(for: ReplayEstimatedFixture.candidates,
            by: ReplayEstimatedFixture.capability, in: ScoringInput(session: document))
        XCTAssertTrue(rerun.events.isEmpty)
        XCTAssertEqual(rerun.alreadySuggested, 1)
    }
}

enum ReplayEstimatedFixture {
    static let capability = AnalysisCapability(id: "fixture.replay-points", version: "1.0.0")
    static let candidates = [PointCandidate(startMs: 1_000, endMs: 2_000, winner: .b, confidence: 0.75)]

    static func make() async throws -> (URL, SessionID) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try SessionStore(root: root)
        let id = SessionID(rawValue: UUID().uuidString)
        let document = ReplayFixtures.archiveOnlySession(id: id)
        try await store.create(document)
        let batch = try SessionSuggestions.pointEvents(for: candidates, by: capability, in: ScoringInput(session: document))
        try await store.append(batch.events, to: id.rawValue)
        return (root, id)
    }
}
