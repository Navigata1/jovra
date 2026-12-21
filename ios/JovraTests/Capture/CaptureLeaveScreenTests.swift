import AVFoundation
import Foundation
import JovraCore
import JovraMedia
import XCTest
@testable import Jovra

/// The fixture camera, counting how often the camera is released.
private final class CountingCamera: CaptureSource, @unchecked Sendable {
    let fixture: FixtureCamera
    private let lock = NSLock()
    private var stopCount = 0

    init(_ fixture: FixtureCamera) { self.fixture = fixture }

    var stops: Int { lock.withLock { stopCount } }
    var mode: SessionRecordingMode { fixture.mode }
    var label: String { fixture.label }

    func prepare(preset: CapturePreset, microphone: SessionRecordingMicrophone) async throws -> CaptureSourceFormat {
        try await fixture.prepare(preset: preset, microphone: microphone)
    }

    func start(at sessionTime: CMTime, onSample: @escaping @Sendable (CaptureSample) throws -> Void,
               onFailure: @escaping @Sendable (any Error) -> Void) async throws {
        try await fixture.start(at: sessionTime, onSample: onSample, onFailure: onFailure)
    }

    func stop() async {
        lock.withLock { stopCount += 1 }
        await fixture.stop()
    }
}

private struct RefusingSink: RecordingSink {
    func saveRecording(sessionID: String, recording: SessionRecording, marks: [SessionMark]) async throws {
        throw CocoaError(.fileWriteOutOfSpace)
    }
}

/// W2-06: leaving the capture route (the route closed by anything, the scene torn down) never abandons a
/// live recording and never keeps the camera: a running or paused recording is stopped and saved, and the
/// camera is released whatever happens on the way.
final class CaptureLeaveScreenTests: XCTestCase {
    private var root: URL!
    private let healthy = DeviceBudgetSnapshot(freeBytes: 8_000_000_000, batteryFraction: 0.78, lowPowerMode: false, thermalState: .nominal)

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    @MainActor
    private func prepared(sink: (any RecordingSink)? = nil) throws -> (NativeCaptureCoordinator, CountingCamera, LocalCaptureLibrary) {
        let library = try LocalCaptureLibrary(root: root)
        let url = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let clock = VirtualCaptureClock()
        let camera = CountingCamera(FixtureCamera(url: url, duration: CMTime(value: 2, timescale: 1), clock: clock))
        let capture = NativeCaptureCoordinator(library: library, source: camera, clock: clock, sink: sink,
                                               budget: FakeDeviceBudget(healthy))
        return (capture, camera, library)
    }

    @MainActor
    private func record(_ capture: NativeCaptureCoordinator, _ camera: CountingCamera) async throws {
        try await capture.prepare(seed: CaptureSetupChoices.defaultSinglesDraft.seed, preset: .init(width: 1280, height: 720),
                                  microphone: .notRequested)
        try await capture.start()
        try await camera.fixture.waitUntilFinished()
    }

    @MainActor
    func testLeavingWhileRecordingStopsAndSavesTheRecordingAndReleasesTheCamera() async throws {
        let (capture, camera, _) = try prepared()
        try await record(capture, camera)
        XCTAssertEqual(capture.status?.phase, .recording)

        try await capture.leaveScreen()

        XCTAssertEqual(capture.status?.phase, .stopped)
        let saved = try XCTUnwrap(capture.savedRecording, "leaving saves the recording instead of leaving it paused")
        XCTAssertTrue(saved.mediaAvailable)
        XCTAssertEqual(saved.segments.count, 1)
        XCTAssertTrue(saved.segments[0].finalized)
        let id = try XCTUnwrap(capture.sessionID)
        let reopened = try LocalCaptureLibrary(root: root)
        let session = try await reopened.load(id)
        XCTAssertEqual(session.recording, saved, "the store has exactly what the screen reports")
        XCTAssertGreaterThanOrEqual(camera.stops, 1)
    }

    @MainActor
    func testLeavingWhilePausedStopsAndSavesTheRecording() async throws {
        let (capture, camera, _) = try prepared()
        try await record(capture, camera)
        try await capture.pause()
        XCTAssertEqual(capture.status?.phase, .paused)

        try await capture.leaveScreen()

        XCTAssertEqual(capture.status?.phase, .stopped)
        XCTAssertNotNil(capture.savedRecording)
        XCTAssertGreaterThanOrEqual(camera.stops, 1)
    }

    @MainActor
    func testLeavingWhileFramingReleasesTheCameraAndLeavesNothingInTheLibrary() async throws {
        let (capture, camera, library) = try prepared()
        try await capture.prepare(seed: CaptureSetupChoices.defaultSinglesDraft.seed, preset: .init(width: 1280, height: 720),
                                  microphone: .notRequested)

        try await capture.leaveScreen()

        XCTAssertEqual(camera.stops, 1, "framing releases the camera exactly once")
        XCTAssertNil(capture.sessionID)
        XCTAssertNil(capture.savedRecording)
        let sessions = try await library.sessions()
        XCTAssertTrue(sessions.isEmpty, "framing and leaving without recording leaves nothing behind")
    }

    @MainActor
    func testLeavingAfterTheRecordingWasSavedDoesNotStopItAgain() async throws {
        let (capture, camera, _) = try prepared()
        try await record(capture, camera)
        try await capture.stop()
        let saved = try XCTUnwrap(capture.savedRecording)

        try await capture.leaveScreen()

        XCTAssertEqual(capture.savedRecording, saved)
        XCTAssertNil(capture.stopFailure)
    }

    @MainActor
    func testLeavingWhenTheFinalSaveFailsStillReleasesTheCameraAndSaysSo() async throws {
        let (capture, camera, _) = try prepared(sink: RefusingSink())
        try await record(capture, camera)
        let stopsBefore = camera.stops

        do { try await capture.leaveScreen(); XCTFail("the refused save must surface") } catch {}

        XCTAssertEqual(capture.stopFailure, .saveFailed, "the journal and segments stay for the next launch's recovery")
        XCTAssertNil(capture.savedRecording)
        XCTAssertGreaterThanOrEqual(camera.stops, stopsBefore + 2, "the engine's stop and the screen's own release both ran")
    }
}
