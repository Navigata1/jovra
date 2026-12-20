import Foundation
import JovraCore
import Testing

/// T33: Replay's rally-only controls save the session's rolls and the clips left out through the store, so the
/// edits survive a relaunch and nothing else in the document moves.
@Suite("Rally-only edits are saved in the session document")
struct RallyPlaybackStoreTests {
    private static func store() async throws -> (SessionStore, URL, SessionDocument) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try SessionStore(root: directory)
        let document = try RallyRollsWriterTests.base()
        try await store.create(document)
        return (store, directory, document)
    }

    @Test("a 4 s post-roll is in the document a new store reads")
    func rollsPersist() async throws {
        let (store, directory, document) = try await Self.store()
        defer { try? FileManager.default.removeItem(at: directory) }
        let returned = try await store.setRallyRolls(preRollMs: 1_500, postRollMs: 4_000, for: document.id)
        let reopened = try await SessionStore(root: directory).load(document.id)
        #expect(reopened.rallyPlayback?.preRollMs == 1_500)
        #expect(reopened.rallyPlayback?.postRollMs == 4_000)
        #expect(returned == reopened)
        #expect(reopened.match == document.match && reopened.recording == document.recording && reopened.marks == document.marks,
                "only rallyPlayback changes")
    }

    @Test("rolls outside 0-5 s in 0.5 s steps are refused and nothing is written")
    func invalidRollsWriteNothing() async throws {
        let (store, directory, document) = try await Self.store()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("sessions/\(document.id)/session.json")
        let before = try Data(contentsOf: file)
        await #expect(throws: RallyError.rollOutOfRange) {
            _ = try await store.setRallyRolls(preRollMs: 1_250, postRollMs: 2_500, for: document.id)
        }
        #expect(try Data(contentsOf: file) == before)
    }

    @Test("select none leaves every clip out; select all puts them back without adding empty clip entries")
    func excludingAndIncludingClips() async throws {
        let (store, directory, document) = try await Self.store()
        defer { try? FileManager.default.removeItem(at: directory) }
        let ids = ["rp-point-1", "rp-point-2", "rp-mark-1"]
        let none = try await store.setRallyClipsExcluded(ids, excluded: true, for: document.id)
        #expect(Set(none.rallyPlayback?.clips?.filter { $0.excluded == true }.map(\.targetId) ?? []) == Set(ids))

        // A clip with its own roll keeps it when it comes back; a clip with nothing else to say loses its entry.
        _ = try await store.setRallyClipRolls(targetId: "rp-point-2", preRollMs: 500, postRollMs: nil, for: document.id)
        let all = try await store.setRallyClipsExcluded(ids + ["rp-point-3"], excluded: false, for: document.id)
        let clips = all.rallyPlayback?.clips ?? []
        #expect(clips.allSatisfy { $0.excluded == nil })
        #expect(clips.map(\.targetId) == ["rp-point-2"], "only the clip with its own pre-roll keeps an entry")
        #expect(clips.first?.preRollMs == 500)
        #expect(try await SessionStore(root: directory).load(document.id) == all)
    }

    @Test("a clip's own rolls are 0-10 s and must name a point or mark")
    func clipRolls() async throws {
        let (store, directory, document) = try await Self.store()
        defer { try? FileManager.default.removeItem(at: directory) }
        let edited = try await store.setRallyClipRolls(targetId: "rp-mark-1", preRollMs: nil, postRollMs: 10_000, for: document.id)
        #expect(edited.rallyPlayback?.clips?.first { $0.targetId == "rp-mark-1" }?.postRollMs == 10_000)
        await #expect(throws: RallyError.unknownTarget) {
            _ = try await store.setRallyClipsExcluded(["not-a-point"], excluded: true, for: document.id)
        }
        await #expect(throws: RallyError.rollOutOfRange) {
            _ = try await store.setRallyClipRolls(targetId: "rp-mark-1", preRollMs: 10_500, postRollMs: nil, for: document.id)
        }
    }
}
