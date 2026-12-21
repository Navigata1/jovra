import AVFoundation
import Foundation
import JovraBenchmark
import JovraCore
import JovraMedia
import Testing

/// T36: where a session's exports go. A clip kept in JOVRA with its audio is passed through; one that leaves the app
/// is re-encoded. Save original hands over the untouched original files. Export data writes the session JSON and the
/// points and stats CSVs, byte-equal to the golden files for the sample match. A copy saved outside JOVRA is recorded
/// with its event-log version, so a later correction marks it "Exported before a correction".
@Suite("Session export destinations", .serialized)
struct SessionExportDestinationsTests {
    @Test func aClipKeptInJOVRAWithItsAudioCopiesTheSourceSamplesAndASavedOneIsRendered() async throws {
        let (store, root, id, recording) = try await recordedSession()
        defer { try? FileManager.default.removeItem(at: root) }
        let original = try await store.sessionDirectory(id).appendingPathComponent(try #require(recording.segments.first).file.path)
        let source = try await encodedVideoSamples(original)
        let service = LocalExportService(store: store)
        let range = MediaRange(fromMs: 500, toMs: 1500)

        let kept = try await service.export(sessionID: id, range: range, includeAudio: true, destination: .app)
        #expect(kept.includesAudio && kept.videoFrames == 30)
        #expect(try await encodedVideoSamples(kept.clip).isSubset(of: source), "passed through: the original's own samples")

        let saved = try await service.export(sessionID: id, range: range, includeAudio: true, destination: .photos)
        #expect(saved.videoFrames == 30)
        #expect(!(try await encodedVideoSamples(saved.clip).isSubset(of: source)), "re-encoded for a copy that leaves JOVRA")
    }

    @Test func saveOriginalHandsOverEveryOriginalFileUntouchedInOrder() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SessionStore(root: root)
        var document = try exportFixtureSession()
        document.match?.log = []; document.exports = nil
        try await store.create(document)
        let recording = try await captureFixture(store: store, id: document.id, resumeAtFiveSeconds: true)
        #expect(recording.segments.count == 2)
        let folder = try await store.sessionDirectory(document.id)

        let original = try await LocalExportService(store: store).original(sessionID: document.id)
        #expect(original.files.map { $0.resolvingSymlinksInPath() } ==
                recording.segments.sorted { $0.index < $1.index }.map { folder.appendingPathComponent($0.file.path).resolvingSymlinksInPath() })
        #expect(original.includesAudio, "the fixture camera recorded with the microphone on")
        #expect(original.eventLogVersion == 0)
        #expect(original.durationMs == recording.durationMs)
    }

    @Test func saveOriginalIsRefusedWhenTheSessionHasNoPlayableOriginal() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SessionStore(root: root)
        let document = try exportFixtureSession()
        try await store.create(document)
        await #expect(throws: LocalExportError.noPlayableSegment) {
            _ = try await LocalExportService(store: store).original(sessionID: document.id)
        }
    }

    @Test func exportDataWritesTheSessionJSONAndTheGoldenPointsAndStatsCSVs() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SessionStore(root: root)
        let document = try ContractCodec.decode(SessionDocument.self, from: Data(contentsOf: Self.golden("jon-vs-alex.session.json")))
        try await store.create(document)
        let destination = root.appendingPathComponent("outbox", isDirectory: true)

        let data = try await LocalExportService(store: store).writeSessionData(sessionID: document.id, into: destination)
        #expect(data.files.map(\.lastPathComponent) == ["jon-vs-alex.session.json", "jon-vs-alex.points.csv", "jon-vs-alex.stats.csv"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).sorted() ==
                ["jon-vs-alex.points.csv", "jon-vs-alex.session.json", "jon-vs-alex.stats.csv"])
        #expect(try Data(contentsOf: data.pointsCSV) == Data(contentsOf: Self.golden("jon-vs-alex.points.csv")))
        #expect(try Data(contentsOf: data.statsCSV) == Data(contentsOf: Self.golden("jon-vs-alex.stats.csv")))
        let written = try ContractCodec.decode(SessionDocument.self, from: Data(contentsOf: data.sessionJSON))
        #expect(written.id == document.id && written.match?.log == document.match?.log)
        #expect(data.eventLogVersion == document.match?.log.map(\.seq).max())
        if let directory = ProcessInfo.processInfo.environment["JOVRA_EXPORT_RECORD_OUTPUT_DIR"] {
            let target = URL(fileURLWithPath: directory).appendingPathComponent("export-data", isDirectory: true)
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: destination, to: target)
        }
    }

    @Test func aCopySavedOutsideJOVRAIsMarkedExportedBeforeACorrectionAfterOne() async throws {
        let (store, root, id, _) = try await recordedSession()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try await store.appendReviewedPoint(winner: .a, startMs: 0, endMs: 1000, for: id)
        let service = LocalExportService(store: store)
        let package = try await service.export(sessionID: id, range: MediaRange(fromMs: 0, toMs: 1000), destination: .photos)
        let saved = try await service.recordSaved(.clip, sessionID: id, destination: .photos,
                                                  eventLogVersion: package.eventLogVersion, includesAudio: package.includesAudio,
                                                  range: MediaRange(fromMs: 0, toMs: 1000))
        #expect(saved.destination == .photos && saved.status == .done && saved.file == nil && saved.eventLogVersion == 1)
        let before = ExportHistory.entries(for: try await store.load(id))
        #expect(before.first?.record == saved, "newest first")
        #expect(before.allSatisfy { !$0.isStale })

        _ = try await store.correctReviewedWinner(pointID: first.id, winner: .b, for: id)
        let after = try await store.load(id)
        let entries = ExportHistory.entries(for: after)
        #expect(entries.map(\.record.kind) == [.clip, .sessionData, .clip], "the Photos copy, then the package kept in JOVRA")
        #expect(entries.allSatisfy { $0.isStale }, "every export was made from version 1; the log is now at 2")

        _ = try await service.recordSaved(.sessionData, sessionID: id, destination: .files, eventLogVersion: 2, includesAudio: false)
        #expect(ExportHistory.entries(for: try await store.load(id)).map(\.isStale) == [false, true, true, true])

        // The document as Swift wrote it, for the reference validator (scripts/spec/validate.py --document).
        if let directory = ProcessInfo.processInfo.environment["JOVRA_EXPORT_RECORD_OUTPUT_DIR"] {
            let folder = URL(fileURLWithPath: directory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try CanonicalJSON.encode(try await store.load(id)).write(to: folder.appendingPathComponent("session-with-exports.json"))
        }
    }

    // MARK: Helpers

    private func recordedSession() async throws -> (SessionStore, URL, String, SessionRecording) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try SessionStore(root: root)
        var document = try exportFixtureSession()
        document.match?.log = []; document.exports = nil
        try await store.create(document)
        let recording = try await captureFixture(store: store, id: document.id)
        return (store, root, document.id, recording)
    }

    private static func golden(_ name: String) -> URL {
        MediaFixtureCatalog.repository().root.appendingPathComponent("spec/fixtures/sample/\(name)")
    }
}
