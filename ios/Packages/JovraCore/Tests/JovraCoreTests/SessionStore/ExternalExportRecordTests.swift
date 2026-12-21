import Foundation
import Testing
import JovraCore

/// T36: a copy saved outside JOVRA (Photos, Files, a share) is recorded with the event-log version it was made from,
/// so a later correction marks it "Exported before a correction". Nothing is kept in the session folder for it.
@Suite("External export records")
struct ExternalExportRecordTests {
    @Test func aSavedCopyIsAppendedWithItsVersionAndSurvivesARelaunch() async throws {
        let (store, root, id) = try await sampleStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let version = try await store.load(id).match?.log.map(\.seq).max() ?? 0
        let record = SessionExportRecord(id: "save-original-1", kind: .original, createdAt: "2026-12-20T10:00:00Z",
                                         eventLogVersion: version, includesAudio: true, destination: .photos, status: .done)
        try await store.recordExternalExport(record, for: id)
        let reopened = try SessionStore(root: root)
        #expect(try await reopened.load(id).exports == [record])
    }

    @Test(arguments: ExternalExportRecordTests.refusals)
    func aRecordThatCouldMisleadIsRefused(_ refusal: Refusal) async throws {
        let (store, root, id) = try await sampleStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let version = try await store.load(id).match?.log.map(\.seq).max() ?? 0
        var record = SessionExportRecord(id: "copy", kind: .clip, createdAt: "2026-12-20T10:00:00Z",
                                         eventLogVersion: version, includesAudio: false, destination: .files, status: .done)
        refusal.change(&record)
        await #expect(throws: SessionStoreError.invalidExports) { try await store.recordExternalExport(record, for: id) }
        #expect(try await store.load(id).exports == nil)
    }

    @Test func theSameIDIsNeverRecordedTwice() async throws {
        let (store, root, id) = try await sampleStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let record = SessionExportRecord(id: "data-1", kind: .sessionData, createdAt: "2026-12-20T10:00:00Z",
                                         eventLogVersion: 0, includesAudio: false, destination: .files, status: .done)
        try await store.recordExternalExport(record, for: id)
        await #expect(throws: SessionStoreError.invalidExports) { try await store.recordExternalExport(record, for: id) }
        #expect(try await store.load(id).exports?.count == 1)
    }

    struct Refusal: Sendable, CustomTestStringConvertible {
        let name: String
        let change: @Sendable (inout SessionExportRecord) -> Void
        var testDescription: String { name }
    }

    static let refusals: [Refusal] = [
        Refusal(name: "kept in the app") { $0.destination = .app },
        Refusal(name: "no destination") { $0.destination = nil },
        Refusal(name: "names a file") { $0.file = RecordFileReference(path: "exports/x/clip.mp4") },
        Refusal(name: "still in progress") { $0.status = .inProgress },
        Refusal(name: "failed without a reason") { $0.status = .failed },
        Refusal(name: "a version later than the log") { $0.eventLogVersion += 1 },
        Refusal(name: "a negative version") { $0.eventLogVersion = -1 },
        Refusal(name: "an empty id") { $0.id = "" },
        Refusal(name: "a backwards range") { $0.range = MediaRange(fromMs: 2000, toMs: 1000) },
    ]

    private func sampleStore() async throws -> (SessionStore, URL, String) {
        var repository = URL(fileURLWithPath: #filePath)
        for _ in 0..<7 { repository.deleteLastPathComponent() }
        var document = try ContractCodec.decode(SessionDocument.self, from: Data(contentsOf:
            repository.appendingPathComponent("spec/fixtures/sample/jon-vs-alex.session.json")))
        document.exports = nil
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try SessionStore(root: root)
        try await store.create(document)
        return (store, root, document.id)
    }
}
