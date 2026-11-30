import AVFoundation
import JovraCore
import JovraMedia
import XCTest
@testable import Jovra

final class CaptureSetupSaveTests: XCTestCase {
    func testSetupPlayerDetailsSurviveARealRecordingAndLibraryReopen() async throws {
        var setup = SessionSetup()
        setup.me = .init(id: "returning-me", name: "  Taylor  ", handedness: .left, backhand: .oneHanded)
        setup.opponent = .init(id: "recent-opponent", name: "Casey", handedness: .right, backhand: .twoHanded)
        setup.firstServer = .opponent
        setup.myTeamStartsNear = false
        var choices = try XCTUnwrap(CaptureSetupChoices(setup))
        // Framing still permits editing names and the toss without dropping the selected players' details.
        choices.playerB = "  Casey renamed  "
        let restored = try JSONDecoder().decode(CaptureSetupChoices.self, from: JSONEncoder().encode(choices))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        let clock = VirtualCaptureClock()
        let camera = FixtureCamera(url: try fixtureURL(), duration: CMTime(value: 1, timescale: 1), clock: clock)
        let engine = CaptureEngine(source: camera, clock: clock, sink: library)
        _ = try await engine.prepare(CaptureRecordingPlan.defaultPreset, microphone: .notRequested)
        let id = try await library.createCapture(restored.seed, mode: camera.mode)
        try await engine.start(sessionID: id.rawValue, folder: library.recordingFolder(id))
        try await camera.waitUntilFinished()
        _ = try await engine.stop()
        let reopened = try LocalCaptureLibrary(root: root)
        let saved = try await reopened.load(id)
        XCTAssertEqual(saved.players, [
            .init(id: "returning-me", displayName: "Taylor", handedness: .left, backhand: .oneHanded, isSelf: true),
            .init(id: "recent-opponent", displayName: "Casey renamed", handedness: .right, backhand: .twoHanded, isSelf: false),
        ])
        XCTAssertEqual(saved.sides?.A, ["returning-me"])
        XCTAssertEqual(saved.sides?.B, ["recent-opponent"])
        XCTAssertEqual(saved.match?.toss.firstServer, "recent-opponent")
        XCTAssertEqual(saved.match?.toss.startingEnds, .init(A: .far, B: .near))
        XCTAssertEqual(saved.original?.state, .saved)
        XCTAssertEqual(saved.sample?.synthetic, true)
        let original = try await reopened.fileURL(id, relativePath: XCTUnwrap(saved.recording.segments.first).file.path)
        let info = try await MediaProbe.probe(original)
        XCTAssertEqual(info.video?.isDecodable, true)
    }

    func testLegacyCaptureChoicesKeepTheirNeutralPlayerDefaults() throws {
        let bytes = Data(#"{"title":"Legacy singles","playerA":"Riley","playerB":"Morgan","format":"bestOfOne","noAd":false,"firstServer":"b","nearPlayer":"a"}"#.utf8)
        let choices = try JSONDecoder().decode(CaptureSetupChoices.self, from: bytes)
        XCTAssertEqual(choices.seed.players.map(\.id), ["player-a", "player-b"])
        XCTAssertEqual(choices.seed.players.map(\.handedness), [.unknown, .unknown])
        XCTAssertEqual(choices.seed.players.map(\.backhand), [.unknown, .unknown])
        XCTAssertEqual(choices.seed.toss.firstServer, "player-b")
    }

    func testSelectedResolutionAndFrameRateReachTheSavedFile() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = try await make1080p60Source(in: root)
        let offered = [60, 30].map { rate in
            CaptureFormatOption(id: "1080p\(rate).wide", width: 1920, height: 1080,
                                framesPerSecond: rate, bitRate: 8_000_000, lens: .wide)
        }
        for rate in [60, 30] {
            var setup = readySetup()
            setup.cameraFormatID = "1080p\(rate).wide"
            setup.microphoneOn = false
            let result = try await record(setup, source: source, offered: offered,
                                          root: root.appendingPathComponent("rate-\(rate)"), permission: .authorized)
            let info = try await MediaProbe.probe(result.url)
            XCTAssertEqual(info.video?.codedWidth, 1920)
            XCTAssertEqual(info.video?.codedHeight, 1080)
            XCTAssertEqual(info.video?.frameRate?.framesPerSecond, Double(rate))
            XCTAssertEqual(result.session.recording.segments.first?.frameRate, .init(num: rate, den: 1))
            try await assertDecodedFrames(result.url, count: rate, rate: rate)
        }
    }

    func testMicrophoneChoiceAndPermissionReachSavedAudioTracks() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try fixtureURL()
        let sourceInfo = try await MediaProbe.probe(source)
        XCTAssertNotNil(sourceInfo.audio, "the synthetic source must have audio for a meaningful off/denied control")
        let offered = [CaptureFormatOption(id: "720p30.fixture", width: 1280, height: 720,
                                         framesPerSecond: 30, bitRate: 4_000_000, lens: .fixture)]
        let cases: [(on: Bool, permission: PermissionState, expected: SessionRecordingMicrophone)] = [
            (true, .authorized, .granted), (false, .authorized, .notRequested), (true, .denied, .denied),
        ]
        for (index, choice) in cases.enumerated() {
            var setup = readySetup()
            setup.cameraFormatID = "720p30.fixture"
            setup.microphoneOn = choice.on
            let result = try await record(setup, source: source, offered: offered,
                                          root: root.appendingPathComponent("audio-\(index)"), permission: choice.permission)
            let info = try await MediaProbe.probe(result.url)
            XCTAssertEqual(info.audio != nil, choice.expected == .granted)
            XCTAssertEqual(result.session.recording.microphone, choice.expected)
            XCTAssertEqual(result.session.recording.segments.first?.hasAudio, choice.expected == .granted)
            try await assertDecodedFrames(result.url, count: 30, rate: 30)
        }
    }

    private func readySetup() -> SessionSetup {
        var setup = SessionSetup()
        setup.me.name = "Taylor"
        setup.opponent.name = "Casey"
        return setup
    }

    private func record(_ setup: SessionSetup, source: URL, offered: [CaptureFormatOption], root: URL,
                        permission: PermissionState) async throws -> (session: SessionDocument, url: URL) {
        let library = try LocalCaptureLibrary(root: root)
        let clock = VirtualCaptureClock()
        let camera = FixtureCamera(url: source, duration: CMTime(value: 1, timescale: 1), clock: clock)
        let engine = CaptureEngine(source: camera, clock: clock, sink: library)
        guard case .record(let microphone) = CaptureRecordingPlan.microphone(on: setup.microphoneOn, permission: permission) else {
            throw CaptureError.invalidState
        }
        _ = try await engine.prepare(CaptureRecordingPlan.preset(for: setup, offered: offered), microphone: microphone)
        let seed = try XCTUnwrap(CaptureSetupChoices(setup)).seed
        let id = try await library.createCapture(seed, mode: camera.mode)
        try await engine.start(sessionID: id.rawValue, folder: library.recordingFolder(id))
        try await camera.waitUntilFinished()
        _ = try await engine.stop()
        let reopened = try LocalCaptureLibrary(root: root)
        let saved = try await reopened.load(id)
        let segment = try XCTUnwrap(saved.recording.segments.first)
        let url = try await reopened.fileURL(id, relativePath: segment.file.path)
        XCTAssertEqual(saved.original?.state, .saved)
        XCTAssertTrue(segment.finalized)
        return (saved, url)
    }

    private func assertDecodedFrames(_ url: URL, count: Int, rate: Int) async throws {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var decoded = 0
        while let sample = output.copyNextSampleBuffer() {
            XCTAssertEqual(CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(sample), CMTime(value: Int64(decoded), timescale: Int32(rate))), 0)
            decoded += 1
        }
        XCTAssertEqual(reader.status, .completed)
        XCTAssertEqual(decoded, count)
    }

    /// A one-second, silent, synthetic source; no camera or user footage is read.
    private func make1080p60Source(in root: URL) async throws -> URL {
        let url = root.appendingPathComponent("synthetic-1080p60.mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 1920, AVVideoHeightKey: 1080,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 1920, kCVPixelBufferHeightKey as String: 1080,
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let pool = try XCTUnwrap(adaptor.pixelBufferPool)
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer), kCVReturnSuccess)
        let pixels = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(pixels, [])
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixels))
        memset(base, 0x80, CVPixelBufferGetBytesPerRow(pixels) * 1080)
        CVPixelBufferUnlockBaseAddress(pixels, [])
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        for index in 0..<60 {
            while !input.isReadyForMoreMediaData {
                guard ContinuousClock.now < deadline else { throw CaptureError.invalidState }
                try await Task.sleep(for: .milliseconds(1))
            }
            XCTAssertTrue(adaptor.append(pixels, withPresentationTime: CMTime(value: Int64(index), timescale: 60)))
        }
        writer.endSession(atSourceTime: CMTime(value: 1, timescale: 1))
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return url
    }

    private func fixtureURL() throws -> URL {
        if let path = ProcessInfo.processInfo.environment["JOVRA_CAPTURE_FIXTURE"] {
            return URL(fileURLWithPath: path)
        }
        return try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
    }
}
