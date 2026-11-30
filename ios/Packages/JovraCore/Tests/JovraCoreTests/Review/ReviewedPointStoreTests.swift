import Foundation
import JovraCore
import Testing

@Test func durableReviewedPointsAndCorrectionsRecomputeLaterScoresAndStats() async throws {
    let root = try FixtureManifest.repository()
    var document = try ContractCodec.decode(SessionDocument.self, from: Data(contentsOf: root.appendingPathComponent("spec/fixtures/sample/jon-vs-alex.session.json")))
    document.match?.log = []
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try SessionStore(root: directory)
    try await store.create(document)
    var events: [SessionPointEvent] = []
    for (index, winner) in [Side.a, .a, .a, .b].enumerated() {
        events.append(try await store.appendReviewedPoint(winner: winner, startMs: index * 1000,
                                                         endMs: (index + 1) * 1000, for: document.id))
    }
    let before = try await store.load(document.id)
    let originalLog = try #require(before.match?.log)
    let correction = try await store.correctReviewedWinner(pointID: events[0].id, winner: .b, for: document.id)
    let reopened = try SessionStore(root: directory)
    let edited = try await reopened.load(document.id)
    #expect(Array(try #require(edited.match?.log).prefix(4)) == originalLog)
    #expect(correction.supersedes == events[0].id)
    let timeline = try ScoringEngine.fold(ScoringInput(session: edited))
    #expect(timeline.points.count == 4)
    #expect(timeline.points[1].call == .init(.points(.init(server: .value0, receiver: .value15))))
    let stats = try StatsEngine.compute(timeline)
    #expect(stats.sides.A.totalPointsWon.n == 2 && stats.sides.A.totalPointsWon.d == 4)
    #expect(timeline.points.allSatisfy { $0.reviewState == .reviewed && $0.provenance == .reviewed })
    _ = try await reopened.correctReviewedWinner(pointID: correction.id, winner: .a, for: document.id)
    let restored = try await reopened.load(document.id)
    let restoredStats = try StatsEngine.compute(ScoringEngine.fold(ScoringInput(session: restored)))
    #expect(restoredStats.sides.A.totalPointsWon.n == 3)
    if let output = ProcessInfo.processInfo.environment["JOVRA_REVIEW_SESSION_OUTPUT"] {
        try CanonicalJSON.encode(restored).write(to: URL(fileURLWithPath: output))
    }
    #expect(restored.recording == document.recording && restored.archive == document.archive)
    let bytes = try Data(contentsOf: directory.appendingPathComponent("sessions/\(document.id)/session.json"))
    await #expect(throws: PointReviewError.invalidRange) {
        _ = try await reopened.appendReviewedPoint(winner: .a, startMs: -1, endMs: 500, for: document.id)
    }
    await #expect(throws: PointReviewError.pointUnavailable) {
        _ = try await reopened.correctReviewedWinner(pointID: events[0].id, winner: .b, for: document.id)
    }
    #expect(try Data(contentsOf: directory.appendingPathComponent("sessions/\(document.id)/session.json")) == bytes)
}

@Test func winnerOnlyCorrectionDoesNotPromoteAnUnreviewedEstimate() async throws {
    let root = try FixtureManifest.repository()
    var document = try ContractCodec.decode(SessionDocument.self, from: Data(contentsOf: root.appendingPathComponent("spec/fixtures/sample/jon-vs-alex.session.json")))
    guard case .point(var point) = try #require(document.match?.log.first) else {
        Issue.record("Sample first entry must be a point"); return
    }
    var estimated = try #require(point.reviewed)
    estimated.provenance = .estimated
    point.detected = estimated; point.reviewed = nil; point.reviewState = .unreviewed
    document.match?.log = [.point(point)]
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try SessionStore(root: directory)
    try await store.create(document)
    await #expect(throws: PointReviewError.reviewedOutcomeRequired) {
        _ = try await store.correctReviewedWinner(pointID: point.id, winner: .b, for: document.id)
    }
    #expect(try await store.load(document.id) == document)
}

@Test(arguments: [Provenance.validated, .estimated])
func userWinnerCorrectionMustNotInheritModelValidation(status: Provenance) async throws {
    let root = try FixtureManifest.repository()
    var document = try ContractCodec.decode(SessionDocument.self, from: Data(contentsOf: root.appendingPathComponent("spec/fixtures/sample/jon-vs-alex.session.json")))
    guard case .point(var point) = try #require(document.match?.log.first) else {
        Issue.record("Expected sample point"); return
    }
    var outcome = try #require(point.reviewed)
    outcome.provenance = status; outcome.source = "model:points@1.0"
    outcome.capabilityId = "points"; outcome.capabilityVersion = "1.0"; outcome.confidence = 0.9
    point.reviewed = outcome; point.reviewState = .reviewed
    document.match?.log = [.point(point)]
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try SessionStore(root: directory); try await store.create(document)
    if status == .estimated {
        await #expect(throws: PointReviewError.reviewedOutcomeRequired) {
            _ = try await store.correctReviewedWinner(pointID: point.id, winner: .b, for: document.id)
        }
        #expect(try await store.load(document.id) == document)
    } else {
        let changed = try await store.correctReviewedWinner(pointID: point.id, winner: .b, for: document.id)
        let edited = try await store.load(document.id)
        #expect(edited.match?.log.first == .point(point))
        #expect(changed.detected == point.detected && changed.reviewed?.serves == outcome.serves)
        #expect(changed.reviewed?.provenance == .reviewed && changed.reviewed?.source == "user")
        #expect(changed.reviewed?.capabilityId == nil && changed.reviewed?.capabilityVersion == nil && changed.reviewed?.confidence == nil)
    }
}

/// T28: one tap on Replay's point card flips a flagged (needs review) point that the player entered by hand. The
/// correction is a reviewed Supersede; the original stays in the log; the refold matches a reference fold of the same
/// log with that one winner changed in place, and ScoringEngine.diff names Point 42 through the last point.
@Test func flippingAFlaggedManualPointAppendsAReviewedSupersedeThatMatchesTheReferenceFold() async throws {
    let root = try FixtureManifest.repository()
    let document = try ContractCodec.decode(SessionDocument.self, from: Data(contentsOf: root.appendingPathComponent("spec/fixtures/sample/jon-vs-alex.session.json")))
    let log = try #require(document.match?.log)
    guard case .point(let point42) = log[41] else { Issue.record("Point 42 must be a point"); return }
    #expect(point42.seq == 42 && point42.reviewState == .needsReview && point42.reviewed?.provenance == .manual)
    #expect(point42.reviewed?.winner == .b, "the fixture has Alex winning Point 42")
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try SessionStore(root: directory)
    try await store.create(document)
    let before = try ScoringEngine.fold(ScoringInput(session: document))

    let correction = try await store.correctReviewedWinner(pointID: point42.id, winner: .a, for: document.id)

    let edited = try await store.load(document.id)
    let editedLog = try #require(edited.match?.log)
    #expect(Array(editedLog.prefix(log.count)) == log, "the original Point 42 event is kept")
    #expect(editedLog.count == log.count + 1)
    #expect(correction.supersedes == point42.id && correction.reviewState == .reviewed)
    #expect(correction.reviewed?.winner == .a && correction.reviewed?.provenance == .reviewed && correction.reviewed?.source == "user")
    #expect(correction.reviewed?.strokeCount == 8 && correction.reviewed?.endType == point42.reviewed?.endType)
    var reference = document
    var flipped = point42
    flipped.reviewed?.winner = .a
    reference.match?.log[41] = .point(flipped)
    let referenceFold = try ScoringEngine.fold(ScoringInput(session: reference))
    let after = try ScoringEngine.fold(ScoringInput(session: edited))
    #expect(after.points.count == 124)
    for (index, (actual, expected)) in zip(after.points, referenceFold.points).enumerated() {
        #expect(actual.before == expected.before && actual.call == expected.call && actual.winner == expected.winner,
                "point \(index + 1) matches the reference fold")
    }
    #expect(after.match.scoreline == referenceFold.match.scoreline)
    let changedPoints = ScoringEngine.diff(before: before, after: after).compactMap { change -> String? in
        if case .point(let id) = change { return id } else { return nil }
    }
    #expect(changedPoints.first == correction.id, "the corrected point is the first change")
    #expect(changedPoints.last == after.points.last?.id, "every later point recomputes")
}
