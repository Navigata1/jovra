import AVFoundation
import JovraCore
import JovraMedia
import XCTest
@testable import Jovra

final class ReplaySegmentTimelineTests: XCTestCase {
    @MainActor
    func testDelayedFirstPicturesLeaveNoVideoUntilEachSegmentStarts() async throws {
        let fixture = try await PausedReplayFixture.record()
        defer { fixture.remove() }
        var recording = fixture.recording
        recording.segments[0].startMs = 9_000
        recording.segments[1].startMs = 29_000
        recording.gaps = [.init(startMs: 0, endMs: 9_000, reason: .other),
                          .init(startMs: 11_000, endMs: 20_000, reason: .backgrounded),
                          .init(startMs: 20_000, endMs: 29_000, reason: .other)]
        recording.durationMs = 31_000
        let store = try SessionStore(root: fixture.root)
        try await store.saveCapture(recording, marks: [], for: fixture.id.rawValue)
        let model = ReplayPlaybackModel(sampleMedia: nil)
        defer { model.close() }
        let reopened = try LocalCaptureLibrary(root: fixture.root)
        await model.open(library: reopened, session: fixture.id)
        XCTAssertEqual(model.currentSessionMs, 9_000)
        XCTAssertEqual(model.sessionDurationMs, 31_000)
        XCTAssertEqual(model.document?.recording.gaps, recording.gaps)
        for start in [9_000, 29_000] {
            await model.seek(toSessionMs: start - 1)
            XCTAssertEqual(model.state, .gap)
            XCTAssertNil(model.controller)
            XCTAssertNil(model.fallbackPlayer)
            await model.seek(toSessionMs: start)
            XCTAssertEqual(model.controller?.currentFrame, 0)
            XCTAssertEqual(model.currentSessionMs, start)
        }
    }

    @MainActor
    func testAnUnlistedRecordingIntervalDoesNotShowThePreviousFilesFrame() async throws {
        let fixture = try await PausedReplayFixture.record()
        defer { fixture.remove() }
        var legacy = fixture.recording
        legacy.gaps = [] // The schema permits segments without a complete gap ledger.
        let store = try SessionStore(root: fixture.root)
        try await store.updateRecording(legacy, for: fixture.id.rawValue)
        if let artifacts = ProcessInfo.processInfo.environment["JOVRA_TEST_ARTIFACTS"] {
            let saved = try await store.load(fixture.id.rawValue)
            try CanonicalJSON.encode(saved).write(to: URL(fileURLWithPath: artifacts).appendingPathComponent("unlisted-session.json"))
        }
        let model = ReplayPlaybackModel(sampleMedia: nil)
        defer { model.close() }
        await model.open(library: fixture.library, session: fixture.id)
        await model.seek(toSessionMs: 3_500)
        XCTAssertNil(model.controller)
        XCTAssertEqual(model.currentSessionMs, 3_500)
        XCTAssertEqual(model.document?.recording.gaps, [], "Do not fabricate a cause or rewrite the old ledger")
        await model.seek(toSessionMs: 6_000)
        XCTAssertEqual(model.controller?.currentFrame, 30)
    }

    @MainActor
    func testCancellingTheCurrentOpenLeavesASelectableStateAndClosesItsRealPlayer() async throws {
        let fixture = try await PausedReplayFixture.record()
        defer { fixture.remove() }
        let gate = SegmentOpenGate()
        let model = ReplayPlaybackModel(sampleMedia: nil, openController: gate.open)
        defer { gate.release(); model.close() }
        await model.open(library: fixture.library, session: fixture.id)
        gate.heldName = URL(fileURLWithPath: fixture.recording.segments[1].file.path).lastPathComponent
        let request = Task { await model.selectSegment(fixture.recording.segments[1].id) }
        try await gate.waitUntilEntered()
        request.cancel()
        gate.release()
        await request.value
        XCTAssertFalse(model.isWorking, "A cancelled current request must not leave the picker disabled forever")
        XCTAssertNil(model.controller)
        await assertTerminallyClosed(try XCTUnwrap(gate.heldController))
        gate.heldName = nil
        await model.selectSegment(fixture.recording.segments[1].id)
        XCTAssertEqual(model.state, .ready)
        XCTAssertEqual(model.sessionOffsetMs, 5_000)
    }

    @MainActor
    func testAnOlderSegmentOpenCannotReplaceANewerSelection() async throws {
        let fixture = try await PausedReplayFixture.record()
        defer { fixture.remove() }
        let gate = SegmentOpenGate()
        let model = ReplayPlaybackModel(sampleMedia: nil, openController: gate.open)
        defer { gate.release(); model.close() }
        await model.open(library: fixture.library, session: fixture.id)
        gate.heldName = URL(fileURLWithPath: fixture.recording.segments[0].file.path).lastPathComponent
        let old = Task { await model.selectSegment(fixture.recording.segments[0].id) }
        try await gate.waitUntilEntered()
        await model.selectSegment(fixture.recording.segments[1].id)
        XCTAssertEqual(model.sessionOffsetMs, 5_000)
        let newest = try XCTUnwrap(model.controller)
        gate.release()
        await old.value
        XCTAssertEqual(model.selectedSegmentID, fixture.recording.segments[1].id)
        XCTAssertTrue(model.controller === newest)
        XCTAssertEqual(model.sessionOffsetMs, 5_000)
        await assertTerminallyClosed(try XCTUnwrap(gate.heldController))
    }

    @MainActor
    func testSeekingARecordedLaterSegmentUsesItsSessionOffsetAndKeepsThePauseGap() async throws {
        let fixture = try await PausedReplayFixture.record()
        defer { fixture.remove() }
        let before = try await fixture.originalBytes()
        if let artifacts = ProcessInfo.processInfo.environment["JOVRA_TEST_ARTIFACTS"] {
            let destination = URL(fileURLWithPath: artifacts).appendingPathComponent("actual-recording")
            for (segment, bytes) in zip(fixture.recording.segments, before) {
                let file = destination.appendingPathComponent(segment.file.path)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try bytes.write(to: file)
            }
            let saved = try await fixture.library.load(fixture.id)
            try CanonicalJSON.encode(saved).write(to: destination.appendingPathComponent("session.json"))
        }
        let model = ReplayPlaybackModel(sampleMedia: nil)
        defer { model.close() }
        await model.open(library: fixture.library, session: fixture.id)
        XCTAssertEqual(model.sessionDurationMs, 7_000)
        XCTAssertEqual(model.controller?.frameCount, 60)
        XCTAssertTrue(model.isSample)

        // A point at 6 s belongs to the second 2 s file, one second after its 5 s session start.
        await model.seek(toSessionMs: 6_000)
        XCTAssertEqual(model.selectedSegmentID, fixture.recording.segments[1].id)
        XCTAssertEqual(model.sessionOffsetMs, 5_000)
        XCTAssertEqual(model.controller?.currentFrame, 30)
        XCTAssertEqual(model.currentSessionMs, 6_000)
        XCTAssertEqual(model.document?.recording.gaps, [.init(startMs: 2_000, endMs: 5_000, reason: .userPaused)])
        let after = try await fixture.originalBytes()
        XCTAssertEqual(after, before)
    }

    @MainActor
    func testSeekingTheRecordedPauseShowsNoUnrecordedFrameAndCanReturnToEitherSegment() async throws {
        let fixture = try await PausedReplayFixture.record()
        defer { fixture.remove() }
        let model = ReplayPlaybackModel(sampleMedia: nil)
        defer { model.close() }
        await model.open(library: fixture.library, session: fixture.id)
        await model.seek(toSessionMs: 3_500)
        XCTAssertNil(model.controller, "The earlier file must not stand in for an unrecorded interval")
        XCTAssertNil(model.fallbackPlayer)
        XCTAssertNil(model.selectedSegmentID)
        XCTAssertEqual(model.currentSessionMs, 3_500)
        XCTAssertNotEqual(model.state, .missing(archived: false), "A known pause is not a missing original")
        await model.seek(toSessionMs: 6_000)
        XCTAssertEqual(model.controller?.currentFrame, 30)
        await model.seek(toSessionMs: 1_000)
        XCTAssertEqual(model.controller?.currentFrame, 30)
        XCTAssertEqual(model.sessionOffsetMs, 0)
        await model.seek(toSessionMs: 7_000)
        XCTAssertEqual(model.selectedSegmentID, fixture.recording.segments[1].id)
        XCTAssertEqual(model.controller?.currentFrame, 59, "The timeline endpoint shows the last recorded frame")
    }

    @MainActor
    func testMissingFirstFileDoesNotHideAHealthyLaterSegmentButArchiveOnlyNeverOpensIt() async throws {
        let fixture = try await PausedReplayFixture.record()
        defer { fixture.remove() }
        let first = try await fixture.library.fileURL(fixture.id, relativePath: fixture.recording.segments[0].file.path)
        try FileManager.default.removeItem(at: first)
        let model = ReplayPlaybackModel(sampleMedia: nil)
        defer { model.close() }
        await model.open(library: fixture.library, session: fixture.id)
        XCTAssertEqual(model.state, .missing(archived: false))
        await model.seek(toSessionMs: 6_000)
        XCTAssertEqual(model.state, .ready)
        XCTAssertEqual(model.controller?.currentFrame, 30)

        let store = try SessionStore(root: fixture.root)
        var recording = fixture.recording
        recording.mediaAvailable = false
        try await store.updateRecording(recording, for: fixture.id.rawValue)
        try await store.update(fixture.id.rawValue, facet: .original(.init(state: .archiveOnly)))
        await model.open(library: fixture.library, session: fixture.id)
        XCTAssertEqual(model.state, .missing(archived: true))
        await model.selectSegment(recording.segments[1].id)
        XCTAssertEqual(model.state, .missing(archived: true))
        XCTAssertNil(model.controller, "An archive-only declaration does not admit a leftover local file")
    }
}

@MainActor
private func assertTerminallyClosed(_ controller: PlaybackController, file: StaticString = #filePath, line: UInt = #line) async {
    // Close fences the controller's commands; the rendering-only raw AVPlayer intentionally retains its item.
    let frame = controller.currentFrame
    controller.play()
    XCTAssertFalse(controller.isPlaying, file: file, line: line)
    await controller.step(byCount: 1)
    XCTAssertEqual(controller.currentFrame, frame, file: file, line: line)
    XCTAssertEqual(controller.player.rate, 0, file: file, line: line)
}

/// Gates the external media-open boundary after a real player is ready; it does not replace the
/// controller or the app's selection logic. The caller explicitly releases the older completion.
@MainActor
private final class SegmentOpenGate {
    var heldName: String?
    var heldController: PlaybackController?
    private var continuation: CheckedContinuation<Void, Never>?
    func open(_ url: URL, _ proxies: URL?, _ saved: SessionSegmentRotationDegrees?) async throws -> PlaybackController {
        let controller = try await PlaybackController.open(url: url, proxyDirectory: proxies, savedRotation: saved)
        if url.lastPathComponent == heldName {
            heldController = controller
            await withCheckedContinuation { continuation = $0 }
        }
        return controller
    }
    func waitUntilEntered() async throws {
        for _ in 0..<1_000 {
            if continuation != nil { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("The requested real media open did not reach its gate")
        throw CocoaError(.coderReadCorrupt)
    }
    func release() { continuation?.resume(); continuation = nil }
}

/// Uses the production sample-buffer writer, pause/resume journal and SessionStore handoff. The
/// expected 2 s + 3 s pause + 2 s timeline is independent of Replay's conversion code.
private struct PausedReplayFixture {
    let root: URL
    let library: LocalCaptureLibrary
    let id: SessionID
    let recording: SessionRecording

    static func record() async throws -> Self {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("replay-segments-\(UUID().uuidString)")
        do {
            let library = try LocalCaptureLibrary(root: root)
            let seed = CaptureSessionSeed(title: "Sample paused match", players: [
                .init(id: "a", displayName: "Player A", handedness: .unknown, backhand: .unknown, isSelf: true),
                .init(id: "b", displayName: "Player B", handedness: .unknown, backhand: .unknown, isSelf: false)
            ], format: .init(presetId: .bestOf1, setsToWin: .value1, gameScoring: .ad,
                            set: .tiebreakSet(.init(games: 6, tiebreakAt: 6, tiebreak: .init(points: 7))), lets: .let),
                toss: .init(firstServer: "a", startingEnds: .init(A: .near, B: .far)))
            let id = try await library.createCapture(seed, mode: .simulatorFixture)
            let source = ProcessInfo.processInfo.environment["JOVRA_TEST_FIXTURE_CAMERA"].map(URL.init(fileURLWithPath:))
                ?? Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4")
            let clock = VirtualCaptureClock()
            let camera = FixtureCamera(url: try XCTUnwrap(source), duration: CMTime(value: 2, timescale: 1), clock: clock)
            let budget = FakeDeviceBudget(.init(freeBytes: 1_000_000_000, batteryFraction: 1,
                                                lowPowerMode: false, thermalState: .nominal))
            let engine = CaptureEngine(source: camera, clock: clock, sink: library, budget: budget)
            _ = try await engine.prepare(.init(width: 1280, height: 720), microphone: .denied)
            try await engine.start(sessionID: id.rawValue, folder: library.recordingFolder(id))
            try await camera.waitUntilFinished()
            try await engine.pause()
            try await clock.wait(until: CMTime(value: 5, timescale: 1))
            try await engine.resume()
            try await camera.waitUntilFinished()
            let recording = try await engine.stop()
            XCTAssertEqual(recording.segments.map(\.startMs), [0, 5_000])
            XCTAssertEqual(recording.segments.map(\.durationMs), [2_000, 2_000])
            XCTAssertEqual(recording.durationMs, 7_000)
            return .init(root: root, library: library, id: id, recording: recording)
        } catch {
            try? FileManager.default.removeItem(at: root)
            throw error
        }
    }

    func originalBytes() async throws -> [Data] {
        var bytes: [Data] = []
        for segment in recording.segments {
            bytes.append(try Data(contentsOf: await library.fileURL(id, relativePath: segment.file.path)))
        }
        return bytes
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}
