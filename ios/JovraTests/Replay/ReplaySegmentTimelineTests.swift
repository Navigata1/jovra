import AVFoundation
import JovraCore
import JovraMedia
import XCTest
@testable import Jovra

final class ReplaySegmentTimelineTests: XCTestCase {
    @MainActor
    func testSeekingARecordedLaterSegmentUsesItsSessionOffsetAndKeepsThePauseGap() async throws {
        let fixture = try await PausedReplayFixture.record()
        defer { fixture.remove() }
        let before = try await fixture.originalBytes()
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
