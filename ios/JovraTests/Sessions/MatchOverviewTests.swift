import Foundation
import JovraCore
import XCTest
#if SWIFT_PACKAGE
@testable import MatchOverviewHost
#else
@testable import Jovra
#endif

final class MatchOverviewTests: XCTestCase {
    func testShippedSavedMatchExposesEngineFractionsAndTheirActualEvidence() throws {
        let document = try demo()
        let before = try CanonicalJSON.encode(document)
        let overview = try MatchOverviewSnapshot(document: document)
        XCTAssertEqual(overview.title, "Jon vs Alex")
        XCTAssertEqual(overview.sideNames[.a], "Jon")
        XCTAssertEqual(overview.sideNames[.b], "Alex")
        XCTAssertEqual(overview.match.scoreline.value, "6-4 6-3")
        XCTAssertEqual(overview.match.winner.value, .a)
        XCTAssertFalse(overview.match.provisional)
        XCTAssertEqual(overview.points.value, .count(124))
        XCTAssertEqual(overview.momentum.window, 10)
        XCTAssertEqual(overview.momentum.series.count, 124)
        XCTAssertEqual(overview.momentum.series.map(\.pointsInWindow), (1...124).map { min($0, 10) })
        XCTAssertEqual(overview.setStarts[1], 0)
        XCTAssertEqual(overview.setStarts.values.sorted(), [0, 1])
        let won = try XCTUnwrap(overview.stat("totalPointsWon", side: overview.focus))
        XCTAssertEqual(won.value, .ratio(try Percent.ratio(n: 72, d: 124)))
        XCTAssertEqual(overview.stat("firstServeIn", side: .a)?.value, .ratio(try Percent.ratio(n: 40, d: 60)))
        XCTAssertEqual(overview.stat("firstServePointsWon", side: .a)?.value, .ratio(try Percent.ratio(n: 28, d: 40)))
        XCTAssertEqual(overview.stat("shots.total")?.value, .count(386))
        XCTAssertEqual(overview.stat("review.completion")?.value, .ratio(try Percent.ratio(n: 116, d: 124)))
        XCTAssertEqual(overview.stat("review.needsReview")?.value, .count(8))
        XCTAssertEqual(won.evidence.provenance, .manual)
        XCTAssertEqual(won.evidence.unreviewedCount, 8)
        XCTAssertTrue(won.evidence.sample)
        XCTAssertEqual(try CanonicalJSON.encode(document), before)
    }

    #if !SWIFT_PACKAGE
    @MainActor
    func testStoryLinksOnlyWithinTheBundledExcerpt() throws {
        let document = try demo(id: "6b8ca17b-856b-5644-b9aa-f1254551cd2d")
        let media = try XCTUnwrap(ReplayPlaybackModel.bundledSampleMedia())
        let story = MatchMomentum(try MatchOverviewSnapshot(document: document, sampleMedia: media))
        // Only the first 20 s of this 63-minute session ship. Point two begins at 24.267 s.
        let missing = SampleMediaCatalog(manifest: media.manifest, directory: nil)
        let unavailable = MatchMomentum(try MatchOverviewSnapshot(document: document, sampleMedia: missing))
        XCTAssertTrue(unavailable.rows.allSatisfy { $0.pointID == nil })
        XCTAssertNotNil(story.rows.first?.pointID)
        XCTAssertTrue(story.rows.count > 1)
        XCTAssertTrue(story.rows.dropFirst().allSatisfy { $0.pointID == nil })
    }

    @MainActor
    func testStoryKeepsGapAndUnfinishedSegmentPointsWithoutOfferingReplay() throws {
        var document = try emptyMatch()
        document.recording.mediaAvailable = true
        document.recording.segments = [0, 3000, 6000].enumerated().map { i, start in
            SessionSegment(id: "part-\(i)", index: i, file: .init(path: "originals/part-\(i).mp4"),
                startMs: start, durationMs: 2000, frameRate: .init(num: 60, den: 1),
                width: 640, height: 360, codec: .h264, hasAudio: false, finalized: i != 2)
        }
        document.match?.log = [0, 2000, 2500, 3000, 6000].enumerated().map { i, start in
            .point(.init(id: UUID().uuidString, seq: i + 1, tStartMs: start, tEndMs: start + 100,
                         reviewed: outcome(.a), reviewState: .reviewed))
        }
        let story = MatchMomentum(try MatchOverviewSnapshot(document: document))
        XCTAssertEqual(story.rows.map { $0.pointID != nil }, [true, false, false, true, false])
    }

    @MainActor
    func testMatchStoryPreservesScoringButOnlyLinksTimedRalliesToTheirEffectiveEvent() throws {
        var document = try demo()
        let penalty = UUID().uuidString, original = UUID().uuidString, correction = UUID().uuidString
        document.match?.log = [
            .penalty(.init(id: penalty, seq: 1, kind: .point, player: document.players[1].id)),
            .point(.init(id: original, seq: 2, tStartMs: 1000, tEndMs: 2000,
                         reviewed: outcome(.a), reviewState: .reviewed)),
            .point(.init(id: UUID().uuidString, seq: 3, reviewed: outcome(.a), reviewState: .reviewed)),
            .point(.init(id: correction, seq: 4, supersedes: original, tStartMs: 1000, tEndMs: 2000,
                         reviewed: outcome(.b), reviewState: .reviewed))
        ]
        let media = try XCTUnwrap(ReplayPlaybackModel.bundledSampleMedia())
        let story = MatchMomentum(try MatchOverviewSnapshot(document: document, sampleMedia: media))
        XCTAssertEqual(story.rows.map(\.balance), [1, 0, 1])
        XCTAssertEqual(story.rows.map(\.point), ["Penalty point 1", "Point 1", "Point 2"])
        let links = story.rows.map { $0.pointID?.rawValue }
        XCTAssertEqual(links, [nil, correction, nil])
    }

    @MainActor
    func testMatchStoryFollowsPlayerAndAudioGraphSharesEveryDenominator() throws {
        var document = try demo()
        let first = MatchMomentum(try MatchOverviewSnapshot(document: document))
        for i in document.players.indices { document.players[i].isSelf = i == 1 }
        let second = MatchMomentum(try MatchOverviewSnapshot(document: document))
        let breaker = TimelineSetRecord(index: 2, rule: .matchTiebreak, games: .init(A: 1, B: 0),
            tiebreak: .value(.init(A: 10, B: 4)), winner: .value(.a), complete: true, byPenalty: false)
        XCTAssertEqual(first.score(breaker, focus: .a), "Set 3 · [10-4]")
        XCTAssertEqual(second.score(breaker, focus: .b), "Set 3 · [4-10]")
        XCTAssertEqual(first.player, "Jon")
        XCTAssertEqual(second.player, "Alex")
        XCTAssertEqual(first.rows.count, 124)
        XCTAssertEqual(second.rows.map(\.balance), first.rows.map { -$0.balance })
        XCTAssertEqual(first.rows.first?.total, 1)
        XCTAssertEqual(first.rows.last?.total, 10)
        XCTAssertEqual(first.rows.compactMap(\.setStart), [0, 1])
        let graph = MomentumAudioGraph(story: second).makeChartDescriptor()
        XCTAssertEqual(graph.series.count, 1)
        let series = try XCTUnwrap(graph.series.first)
        XCTAssertEqual(series.name, second.player)
        XCTAssertEqual(series.dataPoints.count, 124)
        XCTAssertEqual(series.dataPoints.map(\.label), second.rows.map(\.fraction))
    }
    #endif

    func testServeReturnAndPressureFollowTheFocusPlayerAndReportUnobservedRates() throws {
        var document = try demo()
        let a = try MatchOverviewSnapshot(document: document)
        for i in document.players.indices { document.players[i].isSelf = i == 1 }
        let b = try MatchOverviewSnapshot(document: document)
        let empty = try MatchOverviewSnapshot(document: emptyMatch())
        XCTAssertTrue(a.doublesServers.isEmpty)
        XCTAssertEqual(a.focus, .a)
        XCTAssertEqual(b.focus, .b)
        // Independently specified in spec/fixtures/sample/jon-vs-alex.stats.csv.
        for (key, aN, aD, bN, bD) in [
            ("servicePointsWon", 40, 60, 32, 64), ("secondServePointsWon", 12, 20, 11, 26),
            ("returnPointsWon", 32, 64, 20, 60), ("breakPointsSaved", 3, 5, 4, 8),
            ("breakPointsConverted", 4, 8, 2, 5)
        ] {
            for (snapshot, n, d) in [(a, aN, aD), (b, bN, bD)] {
                let stat = try XCTUnwrap(snapshot.stat(key, side: snapshot.focus))
                XCTAssertEqual(stat.value, .ratio(try Percent.ratio(n: n, d: d)), key)
                XCTAssertEqual(stat.evidence.contributingPointIDs.count, d, key)
            }
            let unobserved = try XCTUnwrap(empty.stat(key, side: empty.focus))
            XCTAssertNil(unobserved.value, key)
            XCTAssertEqual(MatchOverviewMetricPresentation(unobserved).value, "—", key)
        }
    }

    func testHumanSetNumbersAndMetricLabelsUseKnownLiteralPresentations() throws {
        let locale = Locale(identifier: "en_US")
        XCTAssertEqual(MatchOverviewLabels.set(index: 0, locale: locale), "Set 1")
        XCTAssertEqual(MatchOverviewLabels.set(index: 1, locale: locale), "Set 2")
        let overview = try MatchOverviewSnapshot(document: demo())
        let won = MatchOverviewMetricPresentation(overview.stat("totalPointsWon", side: .a), locale: locale)
        XCTAssertEqual(won.value, "58%")
        XCTAssertEqual(won.fraction, "72 of 124")
        XCTAssertEqual(MatchOverviewMetricPresentation(overview.stat("shots.total"), locale: locale).value, "386")
        let unknown = MatchOverviewMetricPresentation(nil, locale: locale)
        XCTAssertEqual(unknown.value, "—")
        XCTAssertNil(unknown.fraction)
    }

    func testHeaderAcceptsTheContractsWholeAndFractionalCreatedAtForms() throws {
        for (stamp, fraction) in [("2026-11-30T12:00:00Z", 0.0), ("2026-11-30T12:00:00.1Z", 0.1),
                                  ("2026-11-30T12:00:00.12Z", 0.12), ("2026-11-30T12:00:00.123Z", 0.123)] {
            var document = try emptyMatch()
            document.createdAt = stamp
            let date = try XCTUnwrap(MatchOverviewSnapshot(document: document).createdAt)
            XCTAssertEqual(date.timeIntervalSince1970, 1796040000 + fraction, accuracy: 0.000001)
        }
    }

    @MainActor
    func testReopeningSavedEventsAndCorrectionChangesTotalsWithoutInventingObservations() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let document = try emptyMatch()
        let store = try SessionStore(root: root)
        try await store.create(document)
        let first = SessionPointEvent(id: UUID().uuidString, seq: 1, tStartMs: 0, tEndMs: 1000,
            reviewed: outcome(.a), reviewState: .reviewed)
        let second = SessionPointEvent(id: UUID().uuidString, seq: 2, tStartMs: 1000, tEndMs: 2000,
            reviewed: outcome(.a), reviewState: .reviewed)
        try await store.append([.point(first), .point(second)], to: document.id)
        let saved = try await SessionStore(root: root).load(document.id)
        let original = try CanonicalJSON.encode(saved)
        let overview = try MatchOverviewSnapshot(document: saved)
        XCTAssertEqual(overview.points.value, .count(2))
        XCTAssertEqual(overview.stat("totalPointsWon", side: .a)?.value, .ratio(try Percent.ratio(n: 2, d: 2)))
        XCTAssertNil(overview.stat("firstServeIn", side: .a)?.value)
        XCTAssertNil(overview.stat("shots.total")?.value)
        XCTAssertEqual(overview.matchDurationMs, 2000)
        XCTAssertEqual(overview.videoDurationMs, 12000)
        XCTAssertNil(overview.winner)
        XCTAssertEqual(overview.match.status, .inProgress)
        XCTAssertFalse(overview.isSample)
        let correction = SessionPointEvent(id: UUID().uuidString, seq: 3, supersedes: first.id,
            tStartMs: 0, tEndMs: 1000, reviewed: outcome(.b), reviewState: .reviewed)
        try await store.append([.point(correction)], to: document.id)
        let corrected = try await SessionStore(root: root).load(document.id)
        let refreshed = try MatchOverviewSnapshot(document: corrected)
        XCTAssertEqual(refreshed.points.value, .count(2))
        XCTAssertEqual(overview.momentum.series.map(\.pointsWon), [1, 2])
        XCTAssertEqual(refreshed.momentum.series.map(\.pointsWon), [0, 1])
        XCTAssertEqual(refreshed.momentum.series.map(\.pointsInWindow), [1, 2])
        XCTAssertEqual(overview.stat("winners", side: .a)?.value, .count(2))
        XCTAssertEqual(refreshed.stat("winners", side: .a)?.value, .count(1))
        XCTAssertEqual(refreshed.stat("winners", side: .b)?.value, .count(1))
        XCTAssertEqual(refreshed.stat("rallyLength.unknown")?.value, .count(2))
        XCTAssertEqual(refreshed.stat("rallyLength.0-4")?.value, .count(0))
        XCTAssertEqual(Set(try XCTUnwrap(refreshed.stat("rallyLength.unknown")).evidence.contributingPointIDs),
                       Set([correction.id, second.id]))
        XCTAssertEqual(refreshed.stat("totalPointsWon", side: .a)?.value, .ratio(try Percent.ratio(n: 1, d: 2)))
        XCTAssertEqual(overview.stat("servicePointsWon", side: .a)?.value, .ratio(try Percent.ratio(n: 2, d: 2)))
        XCTAssertEqual(refreshed.stat("servicePointsWon", side: .a)?.value, .ratio(try Percent.ratio(n: 1, d: 2)))
        XCTAssertEqual(refreshed.stat("returnPointsWon", side: .b)?.value, .ratio(try Percent.ratio(n: 1, d: 2)))
        XCTAssertEqual(corrected.match?.log.count, 3)
        XCTAssertEqual(try CanonicalJSON.encode(saved), original)
        let readBack = try await store.load(document.id)
        XCTAssertEqual(readBack, corrected)
    }

    func testUnknownWinnerEmptyObservationsSideBAndExplicitTerminalResults() throws {
        var document = try emptyMatch()
        let empty = try MatchOverviewSnapshot(document: document)
        XCTAssertNil(empty.points.value)
        XCTAssertNil(empty.stat("rallyLength.unknown")?.value)
        XCTAssertNil(empty.stat("winners", side: .a)?.value)
        XCTAssertNil(empty.winner)
        XCTAssertEqual(empty.match.status, .notStarted)
        document.match?.log = [.point(.init(id: UUID().uuidString, seq: 1,
            reviewed: outcome(.unknown), reviewState: .reviewed))]
        let unknown = try MatchOverviewSnapshot(document: document)
        XCTAssertTrue(unknown.match.provisional)
        XCTAssertNil(unknown.winner)
        XCTAssertNil(unknown.points.value)
        XCTAssertTrue(unknown.momentum.series.isEmpty)
        XCTAssertTrue(unknown.setStarts.isEmpty)
        document.match?.log = [.retirement(.init(id: UUID().uuidString, seq: 1, type: .walkover,
            player: document.players[0].id))]
        let walkover = try MatchOverviewSnapshot(document: document)
        XCTAssertEqual(walkover.match.status, .walkover)
        XCTAssertEqual(walkover.winner, .b)
        XCTAssertNil(walkover.points.value)
        var sample = try demo()
        for i in sample.players.indices { sample.players[i].isSelf = i == 1 }
        let sideB = try MatchOverviewSnapshot(document: sample)
        XCTAssertEqual(sideB.focus, .b)
        XCTAssertEqual(MatchOverviewLabels.headline("Points won", for: sideB, paired: true), "Alex: Points won")
        XCTAssertEqual(MatchOverviewLabels.headline("Points won", for: sideB, paired: false), "Points won")
        XCTAssertEqual(sideB.stat("totalPointsWon", side: sideB.focus)?.value, .ratio(try Percent.ratio(n: 52, d: 124)))
        document.match = nil
        XCTAssertThrowsError(try MatchOverviewSnapshot(document: document))
    }

    private func outcome(_ winner: SessionOutcomeWinner) -> SessionOutcome {
        .init(winner: winner, endType: winner == .unknown ? .unknown : .winner, provenance: .reviewed, source: "user")
    }

    private func emptyMatch() throws -> SessionDocument {
        let template = try demo()
        let match = try XCTUnwrap(template.match)
        return SessionDocument(id: UUID().uuidString, sport: .value, createdAt: "2026-11-30T12:00:00Z",
            updatedAt: "2026-11-30T12:00:00Z", title: "Saved synthetic match", sessionKind: .match,
            players: template.players, sides: template.sides,
            match: .init(format: match.format, toss: match.toss, log: []),
            recording: .init(mode: .import, durationMs: 12000, segments: [], gaps: [],
                microphone: .notRequested, mediaAvailable: false), archive: .init(state: .localOnly),
            storage: .init(originals: .none, includeInDeviceBackup: false))
    }

    private func demo(id: String = "b75c57d3-04df-5b4d-b969-32ed5cbfd97a") throws -> SessionDocument {
        #if SWIFT_PACKAGE
        let folder = try XCTUnwrap(Bundle.module.url(forResource: "SampleLibrary", withExtension: "bundle"))
        #else
        let folder = try XCTUnwrap(Bundle.main.url(forResource: "SampleLibrary", withExtension: "bundle"))
        #endif
        let library = try SampleLibrary.load(from: folder.appendingPathComponent("library"),
            mediaManifest: folder.appendingPathComponent("media-manifest.json"),
            analysis: folder.appendingPathComponent("analysis"))
        return try XCTUnwrap(library.sessions.first { $0.id == id })
    }
}
