import AVFoundation
import Foundation
import JovraBenchmark
import JovraCore
import JovraMedia
import Testing

@Suite("Local clip export", .serialized)
struct ClipExporterTests {
    static let catalog = MediaFixtureCatalog.repository()

    @Test func aSingleDecodedFrameExportsWithItsStoredDuration() async throws {
        let source = try Self.catalog.mediaURL(for: Self.catalog.truth(id: "frameCounter/fc-060"))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let duration = CMTime(value: 1, timescale: 60)
        let result = try await ClipExporter.exportClip(source: source,
            range: CMTimeRange(start: .zero, duration: duration), destination: folder.appendingPathComponent("one.mp4"))
        #expect(result.videoFrames == 1)
        #expect(CMTimeCompare(result.duration, duration) == 0)
    }

    @Test(arguments: ["frameCounter/fc-060", "frameCounter/fc-240"])
    func decodedRangeMatchesChosenFrames(id: String) async throws {
        let truth = try Self.catalog.truth(id: id)
        let rate = truth.video.frameRate.frameRate
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appendingPathComponent("clip.mp4")
        let start = CMTime(frame: 17, at: rate), end = CMTime(frame: 47, at: rate)
        let result = try await ClipExporter.exportClip(source: Self.catalog.mediaURL(for: truth),
            range: CMTimeRange(start: start, end: end), destination: target)
        let frames = try await DecodedFrameReader.frames(of: target, truth: truth)
        #expect(frames.first?.code == 17)
        #expect(frames.last?.code == 46)
        #expect(frames.count == 30)
        #expect(result.videoFrames == frames.count)
        #expect(abs(result.duration.seconds - CMTimeSubtract(end, start).seconds) <= 1 / rate.framesPerSecond)
        #expect(try await AVURLAsset(url: target).loadTracks(withMediaType: .audio).isEmpty)
        try retain(target, name: id.replacingOccurrences(of: "/", with: "-") + ".mp4")
    }

    /// Passthrough copies the source's encoded samples (no re-encode) and still presents exactly the chosen frames.
    @Test(arguments: ["frameCounter/fc-060", "frameCounter/fc-240"])
    func passthroughKeepsTheSourceSamplesAndTheChosenFrames(id: String) async throws {
        let truth = try Self.catalog.truth(id: id)
        let rate = truth.video.frameRate.frameRate
        let source = try Self.catalog.mediaURL(for: truth)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appendingPathComponent("clip.mp4")
        let start = CMTime(frame: 17, at: rate), end = CMTime(frame: 47, at: rate)
        let result = try await ClipExporter.exportClip(source: source, range: CMTimeRange(start: start, end: end),
            destination: target, includeAudio: true, encoding: .passthrough)
        let frames = try await DecodedFrameReader.frames(of: target, truth: truth)
        print("T36 passthrough \(id): first \(frames.first?.code ?? -1), last \(frames.last?.code ?? -1), \(frames.count) frames")
        #expect(frames.first?.code == 17)
        #expect(frames.last?.code == 46)
        #expect(frames.count == 30)
        #expect(result.videoFrames == frames.count)
        #expect(abs(result.duration.seconds - CMTimeSubtract(end, start).seconds) <= 1 / rate.framesPerSecond)
        let copied = try await encodedVideoSamples(target), original = try await encodedVideoSamples(source)
        #expect(!copied.isEmpty && copied.isSubset(of: original), "every encoded sample is the source's own bytes")
        try retain(target, name: id.replacingOccurrences(of: "/", with: "-") + "-passthrough.mp4")
    }

    /// The same mid-group cut re-encoded writes samples the source never had, so the passthrough check above can tell
    /// the two apart. (AVFoundation may still reuse samples it does not need to change.)
    @Test(arguments: ["frameCounter/fc-060", "frameCounter/fc-240"])
    func reencodingAMidGroupCutWritesNewSamples(id: String) async throws {
        let truth = try Self.catalog.truth(id: id)
        let rate = truth.video.frameRate.frameRate
        let source = try Self.catalog.mediaURL(for: truth)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appendingPathComponent("clip.mp4")
        _ = try await ClipExporter.exportClip(source: source,
            range: CMTimeRange(start: CMTime(frame: 17, at: rate), end: CMTime(frame: 47, at: rate)),
            destination: target, includeAudio: true, encoding: .reencode)
        let copied = try await encodedVideoSamples(target), original = try await encodedVideoSamples(source)
        print("T36 reencode \(id): \(copied.subtracting(original).count) of \(copied.count) samples are new")
        #expect(!copied.isEmpty && !copied.isSubset(of: original))
    }

    /// An import turned a quarter turn keeps that turn in the clip either way: as the track's transform when the
    /// samples are copied, drawn into the frames when they are rendered.
    @Test(arguments: [ClipEncoding.passthrough, .reencode])
    func aSavedQuarterTurnIsKeptByBothEncodings(encoding: ClipEncoding) async throws {
        let truth = try Self.catalog.truth(id: "frameCounter/fc-060")
        let source = try Self.catalog.mediaURL(for: truth)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appendingPathComponent("clip.mp4")
        _ = try await ClipExporter.exportClip(source: source, range: CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 2)),
            destination: target, savedRotation: .value90, encoding: encoding)
        func displaySize(_ url: URL) async throws -> CGSize {
            let track = try #require(try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first)
            let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
            let shown = size.applying(transform)
            return CGSize(width: abs(shown.width), height: abs(shown.height))
        }
        let input = try await displaySize(source), output = try await displaySize(target)
        #expect(output.width == input.height && output.height == input.width, "\(input) turned is \(output)")
    }

    /// Passthrough only when the file stays in JOVRA with its audio; any copy that leaves the app is re-encoded.
    @Test(arguments: [
        (SessionExportRecordDestination.app, true, ClipEncoding.passthrough),
        (.app, false, .reencode), (.photos, true, .reencode), (.files, true, .reencode), (.share, false, .reencode)
    ])
    func encodingFollowsTheDestinationAndAudio(destination: SessionExportRecordDestination, includeAudio: Bool,
                                               expected: ClipEncoding) {
        #expect(ClipEncoding.for(destination: destination, includeAudio: includeAudio) == expected)
    }

    @Test(arguments: [false, true])
    func audioIsOmittedUnlessExplicitlyIncluded(include: Bool) async throws {
        let truth = try Self.catalog.truth(id: "fixtureCamera/fixture-camera")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appendingPathComponent("clip.mp4")
        let result = try await ClipExporter.exportClip(source: Self.catalog.mediaURL(for: truth),
            range: CMTimeRange(start: CMTime(value: 1, timescale: 1), duration: CMTime(value: 1, timescale: 1)),
            destination: target, includeAudio: include)
        let audio = try await AVURLAsset(url: target).loadTracks(withMediaType: .audio)
        #expect(audio.isEmpty == !include)
        #expect(result.includesAudio == !audio.isEmpty)
        try retain(target, name: include ? "audio-on.mp4" : "audio-off.mp4")
    }

    @Test func capturedFragmentedVideoExportsACompleteLocalRange() async throws {
        let truth = try Self.catalog.truth(id: "fixtureCamera/fixture-camera")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = VirtualCaptureClock()
        let camera = FixtureCamera(url: try Self.catalog.mediaURL(for: truth), duration: CMTime(value: 2, timescale: 1), clock: clock)
        let engine = CaptureEngine(source: camera, clock: clock, sink: ClipCaptureSink())
        _ = try await engine.prepare(CapturePreset(width: 1280, height: 720), microphone: .granted)
        try await engine.start(sessionID: "clip-offset", folder: directory)
        try await camera.waitUntilFinished()
        let recording = try await engine.stop()
        let source = directory.appendingPathComponent(try #require(recording.segments.first).file.path)
        // AVFoundation applies the source edit list: its track start can be zero even when
        // ffprobe reports a positive mux timestamp. Assert the exported media, not that assumption.
        let target = directory.appendingPathComponent("offset-clip.mp4")
        let result = try await ClipExporter.exportClip(source: source,
            range: CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1)), destination: target)
        #expect(result.videoFrames == 30)
        #expect(abs(result.duration.seconds - 1) <= 1.0 / 30)
        try retain(source, name: "captured-offset-source.mp4")
        try retain(target, name: "captured-offset-clip.mp4")
    }

    @Test func invalidRangeAndExistingDestinationPreserveBytes() async throws {
        let truth = try Self.catalog.truth(id: "fixtureCamera/fixture-camera")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appendingPathComponent("existing.mp4")
        let original = Data("existing export stays intact".utf8)
        try original.write(to: target)
        await #expect(throws: (any Error).self) {
            _ = try await ClipExporter.exportClip(source: Self.catalog.mediaURL(for: truth),
                range: CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1)), destination: target)
        }
        #expect(try Data(contentsOf: target) == original)
        let missing = directory.appendingPathComponent("invalid.mp4")
        await #expect(throws: (any Error).self) {
            _ = try await ClipExporter.exportClip(source: Self.catalog.mediaURL(for: truth),
                range: CMTimeRange(start: .zero, duration: .zero), destination: missing)
        }
        #expect(!FileManager.default.fileExists(atPath: missing.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["existing.mp4"])
    }

    private func retain(_ url: URL, name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["JOVRA_CLIP_OUTPUT_DIR"] else { return }
        let folder = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: url, to: folder.appendingPathComponent(name))
    }
}

private actor ClipCaptureSink: RecordingSink {
    func saveRecording(sessionID: String, recording: SessionRecording, marks: [SessionMark]) async throws {}
}
