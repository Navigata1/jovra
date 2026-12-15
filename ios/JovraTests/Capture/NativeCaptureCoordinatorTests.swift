import AVFoundation
import JovraCore
import JovraMedia
import XCTest
@testable import Jovra

final class NativeCaptureCoordinatorTests: XCTestCase {
    @MainActor
    func testPreviewMovesBetweenPhasesWithoutAddingAnotherCameraConnection() {
        let owner = CapturePreviewConnection()
        let session = AVCaptureSession()
        let framing = CapturePreviewSurface()
        let recording = CapturePreviewSurface()
        let first = owner.preview(for: session)
        framing.layer.addSublayer(first)
        let next = owner.preview(for: session)
        recording.layer.addSublayer(next)
        XCTAssertTrue(first === next)
        XCTAssertTrue(first.superlayer === recording.layer)
        XCTAssertTrue(first.session === session)
        XCTAssertTrue(framing.layer.sublayers?.isEmpty ?? true)
        let replacement = AVCaptureSession()
        let afterReset = owner.preview(for: replacement)
        XCTAssertNil(first.superlayer)
        XCTAssertNil(first.session)
        XCTAssertTrue(afterReset.session === replacement)
        XCTAssertTrue(owner.preview(for: replacement) === afterReset)
        XCTAssertFalse(CapturePreviewConnection().preview(for: replacement) === afterReset)
    }

    @MainActor
    func testFixtureCaptureSavesFreshDecodableOriginalThroughTheSharedLibrary() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        let sourceURL = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let clock = VirtualCaptureClock()
        let camera = FixtureCamera(url: sourceURL, duration: CMTime(value: 4, timescale: 1), clock: clock)
        let capture = NativeCaptureCoordinator(library: library, source: camera, clock: clock)
        var setup = SessionSetup()
        setup.sessionName = "Native fixture capture"
        setup.me = .init(id: "returning-me", name: "Taylor", handedness: .left, backhand: .oneHanded)
        setup.opponent = .init(id: "recent-opponent", name: "Casey", handedness: .right, backhand: .twoHanded)
        setup.firstServer = .opponent
        let seed = try XCTUnwrap(CaptureSetupChoices(setup)).seed
        try await capture.prepare(seed: seed, preset: .init(width: 1280, height: 720), microphone: .denied)
        XCTAssertEqual(capture.preflight?.format.hasAudio, false)
        try await capture.start()
        try await camera.waitUntilFinished()
        try await capture.stop()
        let id = try XCTUnwrap(capture.sessionID)
        let saved = try XCTUnwrap(capture.savedRecording)
        XCTAssertTrue(saved.mediaAvailable)
        XCTAssertEqual(saved.microphone, .denied)
        XCTAssertEqual(saved.segments.count, 1)
        XCTAssertTrue(saved.segments[0].finalized)
        let reopened = try LocalCaptureLibrary(root: root)
        let session = try await reopened.load(id)
        XCTAssertEqual(session.recording, saved)
        XCTAssertEqual(session.players, setup.sessionPlayers)
        XCTAssertEqual(session.match?.toss.firstServer, "recent-opponent")
        XCTAssertEqual(session.original?.state, .saved)
        XCTAssertEqual(session.sample?.synthetic, true)
        XCTAssertEqual(session.match?.log.count, 0)
        let original = try await reopened.fileURL(id, relativePath: saved.segments[0].file.path)
        let info = try await MediaProbe.probe(original)
        XCTAssertEqual(info.video?.isDecodable, true)
        XCTAssertNil(info.audio, "Denied microphone cannot block video or silently add sound")
        XCTAssertEqual(info.duration.seconds, 4, accuracy: 1.0 / 30)
        XCTAssertNotEqual(try Data(contentsOf: original), try Data(contentsOf: sourceURL), "Capture re-encodes; it never copies the bundled source")
        let frames = try await Self.decodedFrames(original)
        XCTAssertEqual(frames, 120)
    }

    @MainActor
    func testPreparedFixtureWithSoundSavesAnAudioTrack() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        let url = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let clock = VirtualCaptureClock()
        let camera = FixtureCamera(url: url, duration: CMTime(value: 2, timescale: 1), clock: clock)
        let capture = NativeCaptureCoordinator(library: library, source: camera, clock: clock)
        try await capture.prepare(seed: CaptureSetupChoices.defaultSinglesDraft.seed,
                                  preset: .init(width: 1280, height: 720), microphone: .granted)
        XCTAssertEqual(capture.preflight?.format.hasAudio, true)
        try await capture.start()
        try await camera.waitUntilFinished()
        try await capture.stop()

        let id = try XCTUnwrap(capture.sessionID)
        let reopened = try LocalCaptureLibrary(root: root)
        let session = try await reopened.load(id)
        let segment = try XCTUnwrap(session.recording.segments.first)
        XCTAssertTrue(segment.finalized && segment.hasAudio)
        let original = try await reopened.fileURL(id, relativePath: segment.file.path)
        let info = try await MediaProbe.probe(original)
        let audio = try XCTUnwrap(info.audio)
        XCTAssertGreaterThan(audio.sampleRate, 0)
        XCTAssertGreaterThan(audio.channels, 0)
    }

    private static func decodedFrames(_ url: URL) async throws -> Int {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var count = 0
        while output.copyNextSampleBuffer() != nil { count += 1 }
        XCTAssertEqual(reader.status, .completed)
        return count
    }
}
