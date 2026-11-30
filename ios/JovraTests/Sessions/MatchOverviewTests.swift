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

    private func demo() throws -> SessionDocument {
        #if SWIFT_PACKAGE
        let folder = try XCTUnwrap(Bundle.module.url(forResource: "SampleLibrary", withExtension: "bundle"))
        #else
        let folder = try XCTUnwrap(Bundle.main.url(forResource: "SampleLibrary", withExtension: "bundle"))
        #endif
        let library = try SampleLibrary.load(from: folder.appendingPathComponent("library"),
            mediaManifest: folder.appendingPathComponent("media-manifest.json"),
            analysis: folder.appendingPathComponent("analysis"))
        return try XCTUnwrap(library.sessions.first { $0.id == "b75c57d3-04df-5b4d-b969-32ed5cbfd97a" })
    }
}
