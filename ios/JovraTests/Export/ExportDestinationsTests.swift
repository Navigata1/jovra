import AVFoundation
import JovraCore
import JovraMedia
import Synchronization
import XCTest
@testable import Jovra

/// T36: the add-only Photos rule, the Point / Range / Whole video picker, and saves to Photos and Files recorded
/// only after the destination reports them saved.
final class ExportDestinationsTests: XCTestCase {
    // MARK: Photos add-only

    func testPhotosAsksForAddOnlyOnceAtTheMomentOfNeedAndNeverAgain() async throws {
        let center = FakePermissionsCenter(states: [.photosAdd: .notDetermined], answer: .authorized)
        let photos = RecordingPhotos()
        let file = URL(fileURLWithPath: "/clip.mp4")
        let first = try await PhotosExport.save([file], center: center, photos: photos)
        let second = try await PhotosExport.save([file], center: center, photos: photos)
        XCTAssertEqual(first, .saved)
        XCTAssertEqual(second, .saved)
        XCTAssertEqual(center.requests, [.photosAdd], "one add-only request, then the answer stands")
        XCTAssertEqual(photos.added, [[file], [file]])
    }

    func testDeniedOrRestrictedPhotosAddsNothingAndNeverPromptsAgain() async throws {
        for state in [PermissionState.denied, .restricted] {
            let center = FakePermissionsCenter(states: [.photosAdd: state])
            let photos = RecordingPhotos()
            let outcome = try await PhotosExport.save([URL(fileURLWithPath: "/clip.mp4")], center: center, photos: photos)
            XCTAssertEqual(outcome, .notAllowed, "\(state)")
            XCTAssertTrue(center.requests.isEmpty, "an answered permission is never requested again")
            XCTAssertTrue(photos.added.isEmpty)
        }
    }

    func testAPhotosFailureIsReportedNotSwallowed() async throws {
        let center = FakePermissionsCenter(states: [.photosAdd: .authorized])
        let photos = RecordingPhotos(fails: true)
        let outcome = try await PhotosExport.save([URL(fileURLWithPath: "/clip.mp4")], center: center, photos: photos)
        XCTAssertEqual(outcome, .failed)
        XCTAssertTrue(center.requests.isEmpty, "authorized already: no request at all")
    }

    // MARK: Span picker and saves

    @MainActor
    func testSpanPickerOffersRangeAndWholeVideoAndNudgingSwitchesToRange() async throws {
        let (library, id, root) = try await capturedSession()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = NativeExportModel()
        await model.open(library: library, session: id)
        XCTAssertEqual(model.spans, [.range, .whole], "no point, no Point option")
        XCTAssertEqual(model.span, .whole)
        model.nudge(.end, by: -NativeExportModel.nudgeMs)
        XCTAssertEqual(model.span, .range)
        model.choose(span: .whole)
        XCTAssertEqual(model.span, .whole)
        XCTAssertEqual(model.range, MediaRange(fromMs: 0, toMs: 2000))
        model.choose(span: .range)
        XCTAssertEqual(model.span, .range, "Range shows the time controls even before a nudge")
        XCTAssertEqual(model.range, MediaRange(fromMs: 0, toMs: 2000), "picking Range keeps the times")
    }

    @MainActor
    func testSaveClipToPhotosRecordsOnlyAfterPhotosSavedIt() async throws {
        let (library, id, root) = try await capturedSession()
        defer { try? FileManager.default.removeItem(at: root) }
        let photos = RecordingPhotos()
        let files = RecordingFiles(outcome: .saved)
        let center = FakePermissionsCenter(states: [.photosAdd: .notDetermined])
        let model = NativeExportModel()
        await model.open(library: library, session: id)
        XCTAssertEqual(model.history, [])
        model.nudge(.end, by: -NativeExportModel.nudgeMs); model.nudge(.end, by: -NativeExportModel.nudgeMs)
        model.saveClip(to: .photos, destinations: .init(photos: photos, files: files), permissions: center)
        XCTAssertEqual(model.activity, .clip(.photos))
        try await settle(model)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.notice, "Clip added to Photos.")
        XCTAssertEqual(center.requests, [.photosAdd])
        XCTAssertEqual(photos.added.count, 1)
        XCTAssertEqual(photos.added.first?.map(\.lastPathComponent), ["clip.mp4"])
        let saved = try XCTUnwrap(model.history.first)
        XCTAssertEqual(saved.record.kind, .clip)
        XCTAssertEqual(saved.record.destination, .photos)
        XCTAssertEqual(saved.record.range, MediaRange(fromMs: 0, toMs: 1000))
        XCTAssertNil(saved.record.file, "a copy outside JOVRA has no path in the session folder")
        XCTAssertFalse(saved.isStale)
        XCTAssertTrue(files.offered.isEmpty)
    }

    /// A whole video over the size threshold can still go to Photos or Files: JOVRA asks first, as the sheet says,
    /// and nothing is rendered, requested or recorded before the answer.
    @MainActor
    func testALargeWholeVideoAsksBeforeSavingToPhotosOrFilesAndThenSaves() async throws {
        let (library, id, root) = try await capturedSession()
        defer { try? FileManager.default.removeItem(at: root) }
        let photos = RecordingPhotos()
        let files = RecordingFiles(outcome: .saved)
        let center = FakePermissionsCenter(states: [.photosAdd: .notDetermined], answer: .authorized)
        let destinations = ExportDestinations(photos: photos, files: files)
        let model = NativeExportModel(largeClipBytes: 1)
        await model.open(library: library, session: id)
        model.choose(span: .whole)
        XCTAssertEqual(model.range, MediaRange(fromMs: 0, toMs: 2000))
        XCTAssertTrue(model.isLargeClip)
        XCTAssertTrue(model.canExport, "a large clip is never silently blocked")

        model.saveClip(to: .photos, destinations: destinations, permissions: center)
        XCTAssertEqual(model.pendingLargeClip, .save(.photos))
        XCTAssertTrue(model.awaitingLargeClipConfirmation)
        XCTAssertNil(model.activity, "nothing runs before the answer")
        XCTAssertTrue(center.requests.isEmpty, "Photos is not asked before the player answers")
        model.cancelLargeClip()
        XCTAssertNil(model.pendingLargeClip)
        await model.refreshCurrentVersion()
        XCTAssertEqual(model.history, [], "Cancel records nothing")
        XCTAssertTrue(photos.added.isEmpty)

        model.saveClip(to: .photos, destinations: destinations, permissions: center)
        await model.confirmLargeClip()
        XCTAssertNil(model.pendingLargeClip)
        try await settle(model)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.notice, "Clip added to Photos.")
        XCTAssertEqual(center.requests, [.photosAdd], "one add-only request, after the answer")
        XCTAssertEqual(photos.added.first?.map(\.lastPathComponent), ["clip.mp4"])
        XCTAssertEqual(model.history.first?.record.destination, .photos)
        XCTAssertEqual(model.history.first?.record.range, MediaRange(fromMs: 0, toMs: 2000))

        model.saveClip(to: .files, destinations: destinations, permissions: center)
        XCTAssertEqual(model.pendingLargeClip, .save(.files))
        XCTAssertTrue(files.offered.isEmpty)
        await model.confirmLargeClip()
        try await settle(model)
        XCTAssertEqual(model.notice, "Clip saved to Files.")
        XCTAssertEqual(files.offered.first?.map(\.lastPathComponent), ["clip.mp4"])
        XCTAssertEqual(model.history.first?.record.destination, .files)

        await model.export()
        XCTAssertEqual(model.pendingLargeClip, .keepInJOVRA, "Create export still asks for itself")
        model.cancelLargeClip()
    }

    /// The alert clears its binding as it closes, before the confirm button's Task runs: the answer taken in the
    /// button's action must survive that.
    @MainActor
    func testAYesTakenBeforeTheAlertClosesSurvivesItsCancel() async throws {
        let (library, id, root) = try await capturedSession()
        defer { try? FileManager.default.removeItem(at: root) }
        let photos = RecordingPhotos()
        let model = NativeExportModel(largeClipBytes: 1)
        await model.open(library: library, session: id)
        model.saveClip(to: .photos, destinations: .init(photos: photos, files: RecordingFiles(outcome: .saved)),
                       permissions: FakePermissionsCenter(states: [.photosAdd: .authorized]))
        let answer = model.acceptLargeClip()
        XCTAssertEqual(answer?.action, .save(.photos))
        model.cancelLargeClip() // the alert's binding, as it closes
        await model.perform(answer)
        try await settle(model)
        XCTAssertEqual(model.notice, "Clip added to Photos.")
        XCTAssertEqual(photos.added.count, 1)

        await model.export()
        let keep = model.acceptLargeClip()
        model.cancelLargeClip()
        await model.perform(keep)
        XCTAssertNotNil(model.package, "Create anyway writes the clip")
    }

    @MainActor
    func testDeniedPhotosRecordsNothingAndPointsToSettingsOrFiles() async throws {
        let (library, id, root) = try await capturedSession()
        defer { try? FileManager.default.removeItem(at: root) }
        let photos = RecordingPhotos()
        let model = NativeExportModel()
        await model.open(library: library, session: id)
        model.saveOriginal(to: .photos, destinations: .init(photos: photos, files: RecordingFiles(outcome: .saved)),
                           permissions: FakePermissionsCenter(states: [.photosAdd: .denied]))
        try await settle(model)
        XCTAssertEqual(model.error, "Photos access is off. Allow JOVRA to add photos in Settings, or save to Files instead.")
        XCTAssertTrue(photos.added.isEmpty)
        XCTAssertFalse(model.history.contains { $0.record.destination == .photos })
    }

    @MainActor
    func testSaveOriginalToFilesHandsOverTheUntouchedOriginal() async throws {
        let (library, id, root) = try await capturedSession()
        defer { try? FileManager.default.removeItem(at: root) }
        let files = RecordingFiles(outcome: .saved)
        let model = NativeExportModel()
        await model.open(library: library, session: id)
        let segment = try XCTUnwrap(model.segments.first)
        let original = try await library.fileURL(id, relativePath: segment.file.path)
        model.saveOriginal(to: .files, destinations: .init(photos: RecordingPhotos(), files: files), permissions: FakePermissionsCenter())
        try await settle(model)
        XCTAssertEqual(model.notice, "Original saved to Files.")
        XCTAssertEqual(files.offered.count, 1)
        XCTAssertEqual(files.offered.first?.first?.standardizedFileURL, original.standardizedFileURL, "the original itself, not a render")
        XCTAssertEqual(files.bytes.first, try Data(contentsOf: original))
        XCTAssertEqual(model.history.first?.record.kind, .original)
        XCTAssertEqual(model.history.first?.record.destination, .files)
    }

    @MainActor
    func testCancelledFilesSheetRecordsNothing() async throws {
        let (library, id, root) = try await capturedSession()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = NativeExportModel()
        await model.open(library: library, session: id)
        model.exportData(destinations: .init(photos: RecordingPhotos(), files: RecordingFiles(outcome: .cancelled)))
        try await settle(model)
        XCTAssertEqual(model.notice, "Nothing was saved.")
        XCTAssertNil(model.error)
        XCTAssertEqual(model.history, [])
    }

    @MainActor
    func testExportDataOffersTheSessionJSONAndBothCSVs() async throws {
        let (library, id, root) = try await capturedSession()
        defer { try? FileManager.default.removeItem(at: root) }
        let files = RecordingFiles(outcome: .saved)
        let model = NativeExportModel()
        await model.open(library: library, session: id)
        model.exportData(destinations: .init(photos: RecordingPhotos(), files: files))
        try await settle(model)
        XCTAssertEqual(model.notice, "Session data saved to Files.")
        XCTAssertEqual(files.offered.first?.map(\.lastPathComponent),
                       ["native-export-original.session.json", "native-export-original.points.csv", "native-export-original.stats.csv"])
        XCTAssertTrue(files.bytes.allSatisfy { !$0.isEmpty })
        XCTAssertEqual(model.history.first?.record.kind, .sessionData)
    }

    @MainActor
    func testLeavingJOVRAStopsARunningSaveAndSaysSo() async throws {
        let (library, id, root) = try await capturedSession()
        defer { try? FileManager.default.removeItem(at: root) }
        let photos = RecordingPhotos(stalls: true)
        let model = NativeExportModel()
        await model.open(library: library, session: id)
        model.saveOriginal(to: .photos, destinations: .init(photos: photos, files: RecordingFiles(outcome: .saved)),
                           permissions: FakePermissionsCenter(states: [.photosAdd: .authorized]))
        XCTAssertTrue(model.isBusy)
        model.cancelRunningSave(becauseJOVRAClosed: true)
        XCTAssertFalse(model.isBusy)
        XCTAssertEqual(model.error, "The export stopped because JOVRA left the screen. Nothing was saved. Start it again.")
        try await Task.sleep(for: .milliseconds(300))
        await model.refreshCurrentVersion()
        XCTAssertEqual(model.history, [], "nothing is recorded for a stopped save")
    }

    // MARK: Helpers

    @MainActor
    private func settle(_ model: NativeExportModel, timeout: Duration = .seconds(30)) async throws {
        let deadline = ContinuousClock.now + timeout
        while model.isBusy {
            guard ContinuousClock.now < deadline else { return XCTFail("the save did not finish") }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    @MainActor
    private func capturedSession() async throws -> (LocalCaptureLibrary, SessionID, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = try LocalCaptureLibrary(root: root)
        let source = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let clock = VirtualCaptureClock()
        let camera = FixtureCamera(url: source, duration: CMTime(value: 2, timescale: 1), clock: clock)
        let capture = NativeCaptureCoordinator(library: library, source: camera, clock: clock)
        try await capture.prepare(seed: .init(title: "Native export original", players: [
            .init(id: "a", displayName: "Jon", handedness: .unknown, backhand: .unknown, isSelf: true),
            .init(id: "b", displayName: "Alex", handedness: .unknown, backhand: .unknown, isSelf: false)
        ], format: .init(presetId: .bestOf1, setsToWin: .value1, gameScoring: .ad,
            set: .tiebreakSet(.init(games: 6, tiebreakAt: 6, tiebreak: .init(points: 7))), lets: .let),
            toss: .init(firstServer: "a", startingEnds: .init(A: .near, B: .far))),
            preset: .init(width: 1280, height: 720), microphone: .denied)
        try await capture.start(); try await camera.waitUntilFinished(); try await capture.stop()
        return (library, try XCTUnwrap(capture.sessionID), root)
    }
}

private final class RecordingPhotos: PhotosVideoSaving {
    private let state = Mutex<[[URL]]>([])
    let fails: Bool
    let stalls: Bool
    init(fails: Bool = false, stalls: Bool = false) { self.fails = fails; self.stalls = stalls }
    var added: [[URL]] { state.withLock { $0 } }

    func addVideos(_ files: [URL]) async throws {
        if stalls { while true { try await Task.sleep(for: .milliseconds(50)) } }
        struct Refused: Error {}
        if fails { throw Refused() }
        state.withLock { $0.append(files) }
    }
}

@MainActor private final class RecordingFiles: FilesExporting {
    let outcome: FilesExportOutcome
    private(set) var offered: [[URL]] = []
    private(set) var bytes: [Data] = []
    init(outcome: FilesExportOutcome) { self.outcome = outcome }

    func export(_ files: [URL]) async -> FilesExportOutcome {
        offered.append(files)
        bytes.append(contentsOf: files.map { (try? Data(contentsOf: $0)) ?? Data() })
        return outcome
    }
}
