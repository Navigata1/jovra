import Foundation
import JovraCore
import Testing
@testable import Jovra

/// T62: the 200-session library the scroll smoke launches with (`-library library200`). It must be a real library
/// of 200 listed sessions, every one visibly Sample, with the card variety of the facet fixtures, so the scroll
/// measures cards as players see them rather than 200 copies of one row.
@Suite("Library200 fixture")
struct Library200FixtureTests {
    private static let now = Date(timeIntervalSince1970: 1_797_000_000)

    @Test("the generator makes 200 distinct, newest-first Sample sessions")
    func generatorShape() {
        let sessions = LibraryFixtures.library200Sessions(now: Self.now)
        #expect(sessions.count == LibraryFixtures.library200Count)
        #expect(LibraryFixtures.library200Count == 200)
        #expect(Set(sessions.map(\.id)).count == 200, "every session has its own id")
        #expect(sessions.allSatisfy { $0.sample?.synthetic == true && $0.sample?.generator == LibraryFixtures.generator })
        let created = sessions.map(\.createdAt)
        #expect(created == created.sorted(by: >), "created newest first, so the list order is the generation order")
        #expect(sessions == LibraryFixtures.library200Sessions(now: Self.now), "deterministic for a given clock")
    }

    @Test("its cards vary across every kind and facet value, like a real library")
    func generatorVariety() {
        let sessions = LibraryFixtures.library200Sessions(now: Self.now)
        #expect(Set(sessions.map(\.sessionKind)).count >= 8)
        #expect(Set(sessions.compactMap(\.original?.state)) == Set(SessionOriginalStateState.allCases.filter { $0 != .trashed }))
        #expect(Set(sessions.compactMap(\.analysis?.state)) == Set(SessionAnalysisState.allCases))
        #expect(Set(sessions.compactMap(\.review?.state)) == Set(SessionReviewState.allCases))
        #expect(Set(sessions.map(\.archive.state)) == Set(SessionArchiveStateState.allCases))
        #expect(sessions.contains { $0.notes != nil })
        #expect(sessions.contains { !($0.exports ?? []).isEmpty })
    }

    @Test("the launch seed lists all 200 sessions through the app's library, none in Trash or quarantine")
    func seededLibraryListsAll() async throws {
        let configuration = LaunchConfiguration(arguments: ["Jovra", "-library", "library200"])
        #expect(configuration.library == .library200)
        #expect(configuration.problems.isEmpty)
        guard case .library200? = LibraryLaunchSeed.forLaunch(configuration) else {
            Issue.record("-library library200 must seed the 200-session library")
            return
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lib200-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root, launchSeed: .library200)
        let listing = try await library.libraryEntries()
        #expect(listing.entries.count == 200)
        #expect(listing.trashed.isEmpty)
        #expect(listing.quarantined.isEmpty)
        #expect(listing.entries.allSatisfy { $0.isSample }, "every fixture card carries the Sample badge")
    }
}
