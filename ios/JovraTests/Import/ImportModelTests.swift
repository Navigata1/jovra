import Foundation
import JovraCore
import JovraMedia
import XCTest
@testable import Jovra

/// The S07 import model and copy over the real library (T26). Expected values are hand-written.
final class ImportModelTests: XCTestCase {
    @MainActor
    func testProcessingPosterMatchesTheTurnSavedDuringImport() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        let fixture = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let id = try await library.importFile(fixture, playerName: "Player")
        for turns in 0...1 {
            if turns == 1 { _ = try await library.rotateImport(id) }
            let session = try await library.load(id)
            let image = await ProcessingScreenModel.posterFrame(session, session: id, library: library)
            let poster = try XCTUnwrap(image)
            XCTAssertEqual(poster.width, turns == 0 ? 640 : 360)
            XCTAssertEqual(poster.height, turns == 0 ? 360 : 640)
        }
    }

    @MainActor
    func testBatchReportsEachFileAndHoldsTheDuplicateUntilImportAnyway() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        let fixture = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let notVideo = root.appendingPathComponent("notes.mp4")
        try Data("not a video".utf8).write(to: notVideo)
        let again = root.appendingPathComponent("same rally again.mov")
        try FileManager.default.copyItem(at: fixture, to: again)
        let items = [ImportItem(url: fixture, origin: .files), ImportItem(url: notVideo, origin: .files),
                     ImportItem(url: again, origin: .photos)]

        var queued: [SessionID] = []
        let model = ImportModel(onSaved: { queued.append($0) })
        let finished = expectation(description: "batch finished")
        var single: SessionID?? = .none
        model.start(items, intent: .practice(playerName: "Practice Player"), library: library,
                    availability: SystemImportSourceAvailability()) { single = .some($0); finished.fulfill() }
        await fulfillment(of: [finished], timeout: 30)

        XCTAssertEqual(single, .some(nil), "a batch does not jump to one session's processing route")
        XCTAssertEqual(model.rows.map(\.name), ["fixture-camera-720p30.mp4", "notes.mp4", "same rally again.mov"])
        guard case .saved(let saved) = model.rows[0].status else { return XCTFail("\(model.rows[0].status)") }
        XCTAssertEqual(saved.shortSide, 720)
        XCTAssertEqual(saved.source, .files)
        XCTAssertNil(saved.recordedAt, "the fixture states no creation date")
        XCTAssertEqual(model.rows[1].status, .unsupported(.noVideoTrack))
        guard case .duplicate(_, let existing) = model.rows[2].status else { return XCTFail("\(model.rows[2].status)") }
        XCTAssertEqual(existing, "fixture-camera-720p30")
        XCTAssertTrue(model.needsAttention)
        XCTAssertEqual(queued, [saved.session], "T27: each saved import joins the processing queue; a held duplicate does not")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(".files-imports").path).count, 1)

        await model.importAnyway(model.rows[2].id, library: library)
        guard case .saved(let copy) = model.rows[2].status else { return XCTFail("\(model.rows[2].status)") }
        XCTAssertEqual(copy.source, .photos)
        XCTAssertNotEqual(copy.session, saved.session)
        XCTAssertEqual(queued, [saved.session, copy.session], "Import anyway queues the new session")
        let sessions = try await library.sessions()
        XCTAssertEqual(Set(sessions.map(\.id)), [saved.session.rawValue, copy.session.rawValue])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(".files-imports").path), [])

        await model.rotate(model.rows[0].id, library: library)
        guard case .saved(let turned) = model.rows[0].status else { return XCTFail() }
        XCTAssertEqual(turned.manualQuarterTurns, 1)
        let rotated = try await library.load(saved.session).recording.segments.first?.rotationDegrees
        XCTAssertEqual(rotated, .value90)
    }

    @MainActor
    func testOneCleanImportHandsItsSessionToTheProcessingRoute() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        let fixture = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        var queued: [SessionID] = []
        let model = ImportModel(onSaved: { queued.append($0) })
        let finished = expectation(description: "finished")
        var single: SessionID?
        model.start([ImportItem(url: fixture, origin: .files)], intent: .practice(playerName: "P"), library: library,
                    availability: SystemImportSourceAvailability()) { single = $0; finished.fulfill() }
        await fulfillment(of: [finished], timeout: 30)
        let id = try XCTUnwrap(single)
        let sessions = try await library.sessions()
        XCTAssertEqual(sessions.map(\.id), [id.rawValue])
        XCTAssertEqual(queued, [id], "the session is queued for processing before its route is presented")
    }

    @MainActor
    func testDiscardingLeavesNoHeldCopyAndOpenExistingKeepsOneSession() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        let fixture = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let first = try await library.importFile(fixture, playerName: "P")
        for choice in ["open", "leave"] {
            let model = ImportModel()
            let finished = expectation(description: choice)
            model.start([ImportItem(url: fixture, origin: .files)], intent: .practice(playerName: "P"), library: library,
                        availability: SystemImportSourceAvailability()) { _ in finished.fulfill() }
            await fulfillment(of: [finished], timeout: 30)
            if choice == "open" {
                let opened = await model.openExisting(model.rows[0].id, library: library)
                XCTAssertEqual(opened, first)
                XCTAssertEqual(model.rows[0].status, .openedExisting(first))
            } else {
                await model.discardHeldCopies(library: library)
            }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(".files-imports").path), [])
        }
        let sessions = try await library.sessions()
        XCTAssertEqual(sessions.map(\.id), [first.rawValue])
    }

    @MainActor
    func testReplacingAnUnresolvedDuplicateReleasesOnlyTheOldStagingFolder() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        let fixture = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let original = try await library.importFile(fixture, playerName: "P")
        let model = ImportModel()
        let staging = root.appendingPathComponent(".files-imports")
        var previous: String?
        for attempt in 1...2 {
            let done = expectation(description: "duplicate batch \(attempt)")
            model.start([ImportItem(url: fixture, origin: .files)], intent: .practice(playerName: "P"),
                        library: library, availability: SystemImportSourceAvailability()) { _ in done.fulfill() }
            await fulfillment(of: [done], timeout: 30)
            XCTAssertTrue(model.needsAttention)
            let folders = try FileManager.default.contentsOfDirectory(atPath: staging.path)
            XCTAssertEqual(folders.count, 1)
            if let previous { XCTAssertFalse(folders.contains(previous)) }
            previous = try XCTUnwrap(folders.first)
        }
        let opened = await model.openExisting(try XCTUnwrap(model.rows.first?.id), library: library)
        XCTAssertEqual(opened, original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: staging.path), [])
    }

    @MainActor
    func testReplacingADuplicateWithAnUnsuccessfulPhotosHandoverReleasesTheCopy() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        let fixture = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let original = try await library.importFile(fixture, playerName: "P")
        let model = ImportModel()
        let done = expectation(description: "duplicate ready")
        model.start([ImportItem(url: fixture, origin: .files)], intent: .practice(playerName: "P"),
                    library: library, availability: SystemImportSourceAvailability()) { _ in done.fulfill() }
        await fulfillment(of: [done], timeout: 30)
        XCTAssertTrue(model.needsAttention)
        let failed = expectation(description: "Photos failed")
        model.beginReceiving(1, library: library) {
            model.finishReceiving(failures: 1)
            failed.fulfill()
        }
        await fulfillment(of: [failed], timeout: 10)
        XCTAssertEqual(model.rows.map(\.status), [.failed(.unreadable)])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(".files-imports").path), [])
        let ids = try await library.sessions().map(\.id)
        XCTAssertEqual(ids, [original.rawValue])
    }

    @MainActor
    func testLeavingDuringPhotosHandoverRefusesALateFile() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        let fixture = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let folder = try ImportInbox.newFolder()
        let received = folder.appendingPathComponent("rally.mov")
        try FileManager.default.copyItem(at: fixture, to: received)
        let model = ImportModel()
        let started = expectation(description: "Photos waiting")
        let finished = expectation(description: "hand-over finished")
        var gate: CheckedContinuation<Void, Never>?
        model.beginReceiving(1, library: library) {
            await withCheckedContinuation { gate = $0; started.fulfill() }
            model.start([ImportItem(url: received, origin: .photos)], intent: .practice(playerName: "P"),
                        library: library, availability: SystemImportSourceAvailability(),
                        cleanup: { ImportInbox.remove([received]) }) { session in
                XCTAssertNil(session)
                finished.fulfill()
            }
        }
        await fulfillment(of: [started], timeout: 5)
        await model.discardHeldCopies(library: library)
        gate?.resume()
        await fulfillment(of: [finished], timeout: 30)
        let sessions = try await library.sessions()
        XCTAssertTrue(sessions.isEmpty)
        XCTAssertEqual(model.rows.map(\.status), [.cancelled])
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testInboxCleanupLeavesSimilarlyNamedFoldersAlone() throws {
        let sibling = ImportInbox.root.deletingLastPathComponent().appendingPathComponent("ImportInbox-copy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: sibling) }
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        let outside = sibling.appendingPathComponent("original.mov")
        let bytes = Data("synthetic original".utf8)
        try bytes.write(to: outside)
        let received = try ImportInbox.newFolder().appendingPathComponent("copy.mov")
        try bytes.write(to: received)
        ImportInbox.remove([outside, received])
        XCTAssertFalse(FileManager.default.fileExists(atPath: received.path))
        XCTAssertEqual(try Data(contentsOf: outside), bytes)
    }

    func testOpeningAnotherImportScreenPreservesActivePhotosTransfers() throws {
        ImportInbox.sweep()
        let first = try ImportInbox.newFolder().appendingPathComponent("first.mov")
        let second = try ImportInbox.newFolder().appendingPathComponent("second.mov")
        defer { ImportInbox.remove([first, second]) }
        try Data([1]).write(to: first)
        try Data([2]).write(to: second)
        ImportInbox.sweep()
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
    }

    func testFailedPhotosCopyLeavesNoNewFolder() throws {
        let active = try ImportInbox.newFolder().appendingPathComponent("active.mov")
        defer { ImportInbox.remove([active]) }
        let before = try FileManager.default.contentsOfDirectory(atPath: ImportInbox.root.path)
        XCTAssertThrowsError(try ImportInbox.copyReceivedFile(active.deletingLastPathComponent().appendingPathComponent("missing.mov")))
        let after = try FileManager.default.contentsOfDirectory(atPath: ImportInbox.root.path)
        XCTAssertEqual(Set(after), Set(before))
    }

    func testLaunchSweepRemovesOnlyAbandonedTransferFolders() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let previous = root.appendingPathComponent(UUID().uuidString)
        let other = root.appendingPathComponent("other")
        let file = root.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: previous, withIntermediateDirectories: true)
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        try Data([1]).write(to: file)
        ImportInbox.removeAbandonedFolders(in: root)
        XCTAssertFalse(fm.fileExists(atPath: previous.path))
        XCTAssertTrue(fm.fileExists(atPath: other.path))
        XCTAssertTrue(fm.fileExists(atPath: file.path))
    }

    func testRedirectedInboxCannotCreateOrRemoveTransferFolders() throws {
        let fm = FileManager.default
        let parent = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: parent) }
        let unrelated = parent.appendingPathComponent("other")
        let original = unrelated.appendingPathComponent(UUID().uuidString)
        let inbox = parent.appendingPathComponent("redirected")
        try fm.createDirectory(at: original, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: inbox, withDestinationURL: unrelated)
        ImportInbox.removeAbandonedFolders(in: inbox)
        XCTAssertThrowsError(try ImportInbox.newFolder(in: inbox))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: unrelated.path), [original.lastPathComponent])
    }

    func testInboxCleanupRefusesAReplacedTransferFolder() throws {
        let fm = FileManager.default
        let folder = try ImportInbox.newFolder()
        let moved = folder.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try fm.moveItem(at: folder, to: moved)
        defer { try? fm.removeItem(at: moved) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let replacement = folder.appendingPathComponent("copy.mov")
        try Data([1]).write(to: replacement)
        ImportInbox.remove([replacement])
        XCTAssertTrue(fm.fileExists(atPath: replacement.path))
    }

    /// Process death mid-import, simulated in process: the first library's import is frozen with its staged
    /// copy and document on disk (never published); a second library on the same root is the relaunch.
    func testRelaunchAfterDeathMidImportLeavesTheCompletedSessionAndNoPartialFolder() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let completed = try await LocalCaptureLibrary(root: root).importFile(fixture, playerName: "Completed")

        let frozen = DispatchSemaphore(value: 0), reached = DispatchSemaphore(value: 0)
        let dying = try LocalCaptureLibrary(root: root) { checkpoint in
            guard case .documentRenamed(let url) = checkpoint, url.pathComponents.contains(".files-imports") else { return }
            reached.signal()
            frozen.wait()
        }
        let second = root.appendingPathComponent("second.mov")
        var bytes = try Data(contentsOf: fixture)
        bytes[15] ^= 1 // a different file (ftyp minor version), so it is not a duplicate
        try bytes.write(to: second)
        let abandoned = Task.detached { try? await dying.importFile(second, playerName: "Interrupted") }
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async { reached.wait(); continuation.resume() }
        }
        let staging = root.appendingPathComponent(".files-imports")
        let partial = try FileManager.default.contentsOfDirectory(atPath: staging.path)
        XCTAssertEqual(partial.count, 1, "the interrupted import has a partial folder on disk")

        let relaunched = try LocalCaptureLibrary(root: root)
        let sessions = try await relaunched.sessions()
        XCTAssertEqual(sessions.map(\.id), [completed.rawValue])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: staging.path), [], "relaunch removed the partial folder")
        frozen.signal()
        _ = await abandoned.value
        let after = try await relaunched.sessions()
        XCTAssertEqual(after.map(\.id), [completed.rawValue], "the frozen import can never publish into the relaunched library")
    }

    /// Story 110: "Cancel import" while Photos is still handing items over (an iCloud Photos download) imports nothing,
    /// stops the hand-over and removes the copies already received.
    @MainActor
    func testCancelWhilePhotosHandsOverImportsNothingAndRemovesTheInboxCopies() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        let fixture = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let folder = try ImportInbox.newFolder()
        let received = folder.appendingPathComponent("rally.mov")
        try FileManager.default.copyItem(at: fixture, to: received)

        let model = ImportModel()
        let finished = expectation(description: "hand-over finished")
        var gate: CheckedContinuation<Void, Never>?
        let waiting = expectation(description: "hand-over waiting")
        var handOverSawCancellation = false
        var single: SessionID?? = .none
        model.beginReceiving(2, library: library) {
            await withCheckedContinuation { gate = $0; waiting.fulfill() }
            handOverSawCancellation = Task.isCancelled
            // The picker finished one item and failed the other anyway; the screen hands over what it has.
            model.start([ImportItem(url: received, origin: .photos)], intent: .practice(playerName: "P"), library: library,
                        availability: SystemImportSourceAvailability(), failedBeforeCopy: 1,
                        cleanup: { ImportInbox.remove([received]) }) { single = .some($0); finished.fulfill() }
        }
        await fulfillment(of: [waiting], timeout: 5)
        XCTAssertEqual(model.rows.map(\.status), [.receiving, .receiving])
        model.cancel()
        XCTAssertTrue(model.isCancelling)
        gate?.resume()
        await fulfillment(of: [finished], timeout: 30)

        XCTAssertTrue(handOverSawCancellation, "Cancel stops the Photos hand-over itself")
        XCTAssertEqual(single, .some(nil))
        XCTAssertEqual(model.rows.map(\.status), [.cancelled, .cancelled])
        XCTAssertFalse(model.isRunning)
        XCTAssertFalse(model.isCancelling)
        let sessions = try await library.sessions()
        XCTAssertTrue(sessions.isEmpty, "nothing is saved after Cancel")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "the received copy is removed")
    }

    /// A hand-over cancelled before any item arrived ends as cancelled rows, not as failures.
    @MainActor
    func testCancelBeforeAnyPhotosItemArrivesShowsCancelledRows() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        let model = ImportModel()
        let done = expectation(description: "done")
        model.beginReceiving(1, library: library) {
            model.finishReceiving(failures: 1)
            done.fulfill()
        }
        model.cancel()
        await fulfillment(of: [done], timeout: 5)
        XCTAssertEqual(model.rows.map(\.status), [.cancelled])
        XCTAssertFalse(model.isRunning)
    }

    func testUnsupportedAndFailedRowsNameTheProblem() {
        XCTAssertEqual(ImportRowCopy.unsupported(.codec("FFV1")),
                       "It uses the FFV1 codec. Convert it to HEVC or H.264, then import it again.")
        XCTAssertEqual(ImportRowCopy.unsupported(.container("mkv")),
                       "MKV files aren't supported. Save it as MOV or MP4, then import it again.")
        XCTAssertEqual(ImportRowCopy.unsupported(.frameRate(FrameRate(frames: 15))), "It's 15 fps. JOVRA imports 24 to 240 fps.")
        XCTAssertEqual(ImportRowCopy.unsupported(.resolution(width: 7680, height: 4320)),
                       "It's 7680 × 4320. JOVRA imports up to 4K (4096 pixels on the long side) and at least 240p.")
        XCTAssertEqual(ImportRowCopy.title(for: .waitingForDownload), "Waiting for download")
        let video = ImportModel.SavedVideo(session: .init(rawValue: "s"), title: "t", durationMs: 12_000, shortSide: 1080,
                                           recordedAt: nil, source: .photos, rotationDegrees: 0)
        XCTAssertEqual(ImportRowCopy.metadata(video), "12 sec · 1080p · Photos · Date not in file")
        XCTAssertNil(ImportRowCopy.rotationText(quarterTurns: 4))
        XCTAssertEqual(ImportRowCopy.rotationText(quarterTurns: 1),
                       "Turn saved: 90° clockwise. Replay and exported clips use this turn. The original file is unchanged.")
    }
}
