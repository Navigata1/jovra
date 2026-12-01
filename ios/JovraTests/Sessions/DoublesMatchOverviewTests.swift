import Foundation
import JovraCore
import XCTest
#if SWIFT_PACKAGE
@testable import MatchOverviewHost
#else
@testable import Jovra
#endif

final class DoublesMatchOverviewTests: XCTestCase {
    func testDoublesOverviewKeepsPartnersSeparateAndShowsUnobservedServers() throws {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle(for: Self.self)
        #endif
        let url = try XCTUnwrap(bundle.url(forResource: "T03-doubles-per-server", withExtension: "json"))
        struct Fixture: Decodable { let input: ScoringInput }
        let input = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url)).input
        var document = SessionDocument(id: UUID().uuidString, sport: .value, createdAt: "2026-11-30T12:00:00Z",
            updatedAt: "2026-11-30T12:00:00Z", title: "Doubles practice match", sessionKind: .match,
            players: input.players, sides: input.sides, match: .init(format: input.format, toss: input.toss, log: input.log),
            recording: .init(mode: .import, segments: [], gaps: [], microphone: .notRequested, mediaAvailable: false),
            archive: .init(state: .localOnly), storage: .init(originals: .none, includeInDeviceBackup: false))
        // A saved document may list players in a different order than its teams.
        document.players.reverse()
        let saved = try MatchOverviewSnapshot(document: document)
        XCTAssertEqual(saved.doublesServers.map(\.displayName), ["Ann", "Amy", "Ben", "Bob"])
        let ann = try XCTUnwrap(saved.stat("firstServeIn", server: "ann"))
        let ben = try XCTUnwrap(saved.stat("firstServeIn", server: "ben"))
        XCTAssertEqual(ann.value, .ratio(try Percent.ratio(n: 3, d: 5)))
        XCTAssertEqual(ben.value, .ratio(try Percent.ratio(n: 4, d: 4)))
        XCTAssertEqual(saved.stat("servicePointsWon", server: "ann")?.value, .ratio(try Percent.ratio(n: 4, d: 5)))
        XCTAssertEqual(saved.stat("doubleFaults", server: "ann")?.value, .count(1))
        XCTAssertEqual(saved.stat("aces", server: "ann")?.value, .count(2))
        XCTAssertEqual(ann.evidence.provenance, .manual)
        XCTAssertFalse(ann.evidence.sample)
        XCTAssertEqual(ann.evidence.contributingPointIDs.count, 5)
        XCTAssertEqual(ben.evidence.contributingPointIDs.count, 4)
        XCTAssertTrue(Set(ann.evidence.contributingPointIDs).isDisjoint(with: ben.evidence.contributingPointIDs))
        XCTAssertNil(saved.stat("firstServeIn", server: "amy")?.value)
        XCTAssertNil(saved.stat("firstServeIn", server: "bob")?.value)

        // Separate the identical names of two teammates and an opponent, keeping the engine's player IDs.
        for index in document.players.indices where document.players[index].id != "bob" {
            document.players[index].displayName = "Ann"
        }
        let sameNames = try MatchOverviewSnapshot(document: document)
        XCTAssertEqual(sameNames.doublesServers.map(\.id), ["ann", "amy", "ben", "bob"])
        XCTAssertEqual(sameNames.doublesServers.map(\.displayName),
                       ["Team A, player 1 · Ann (you)", "Team A, player 2 · Ann",
                        "Team B, player 1 · Ann", "Team B, player 2 · Bob"])
        XCTAssertEqual(sameNames.stat("firstServeIn", server: "ann")?.value, ann.value)
        XCTAssertNil(sameNames.stat("firstServeIn", server: "amy")?.value)
        XCTAssertEqual(sameNames.stat("firstServeIn", server: "ben")?.value, ben.value)

        // A player's actual name can itself look exactly like a generated qualifier.
        let opponent = try XCTUnwrap(document.players.firstIndex { $0.id == "ben" })
        document.players[opponent].displayName = "Ann (you)"
        let qualifiedNames = try MatchOverviewSnapshot(document: document).doublesServers.map(\.displayName)
        XCTAssertEqual(Set(qualifiedNames).count, 4)
        XCTAssertEqual(qualifiedNames[2], "Team B, player 1 · Ann (you)")
    }
}
