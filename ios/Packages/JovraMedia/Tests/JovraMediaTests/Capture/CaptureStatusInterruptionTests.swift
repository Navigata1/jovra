import AVFoundation
import Foundation
import Testing
import JovraCore
@testable import JovraMedia
import JovraBenchmark

// T17: the recording screen reads what the journal holds, never a guess. The status says which interruption
// is pending ("Recording stopped at 00:03 — Resume?") and lists every recorded gap ("Gap 00:03–00:20 ·
// interruption"). Expected values are literals from the fixture's 3 s clip and the injected clock.

private actor DiscardingSink: RecordingSink {
    func saveRecording(sessionID: String, recording: SessionRecording, marks: [SessionMark]) async throws {}
}

private func fixtureURL() throws -> URL {
    let catalog = MediaFixtureCatalog.repository(filePath: #filePath)
    return try catalog.mediaURL(for: catalog.truth(id: "fixtureCamera/fixture-camera"))
}

@Test func anInterruptionIsPendingInTheStatusUntilResumeRecordsItAsAGap() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("t17-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let clock = VirtualCaptureClock()
    let camera = FixtureCamera(url: try fixtureURL(), duration: CMTime(value: 3, timescale: 1), clock: clock)
    let engine = CaptureEngine(source: camera, clock: clock, sink: DiscardingSink())
    _ = try await engine.prepare(CapturePreset(width: 1280, height: 720), microphone: .denied)
    #expect(engine.status.interruption == nil)
    #expect(engine.status.gaps.isEmpty)

    try await engine.start(sessionID: "interruption-status", folder: folder)
    try await camera.waitUntilFinished()
    try await engine.interrupt(reason: .interruption)

    let interrupted = engine.status
    #expect(interrupted.phase == .paused)
    #expect(interrupted.interruption == CaptureInterruption(startMs: 3000, reason: .interruption))
    #expect(interrupted.gaps.isEmpty, "A pending interruption is not a recorded gap until the player resumes or stops")

    clock.advance(by: CMTimeSubtract(CMTime(value: 20, timescale: 1), clock.now()))
    try await engine.resume()
    let resumed = engine.status
    #expect(resumed.phase == .recording)
    #expect(resumed.interruption == nil)
    #expect(resumed.gaps == [SessionGap(startMs: 3000, endMs: 20_000, reason: .interruption)])
    try await camera.waitUntilFinished()
    _ = try await engine.stop()
}

@Test func aPlayerPauseIsNotReportedAsAnInterruption() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("t17-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let clock = VirtualCaptureClock()
    let camera = FixtureCamera(url: try fixtureURL(), duration: CMTime(value: 1, timescale: 1), clock: clock)
    let engine = CaptureEngine(source: camera, clock: clock, sink: DiscardingSink())
    _ = try await engine.prepare(CapturePreset(width: 1280, height: 720), microphone: .denied)
    try await engine.start(sessionID: "pause-status", folder: folder)
    try await camera.waitUntilFinished()
    try await engine.pause()
    #expect(engine.status.phase == .paused)
    #expect(engine.status.interruption == nil)
    _ = try await engine.stop()
    #expect(engine.status.gaps.map(\.reason) == [.userPaused])
}

private actor TemporarilyUnavailableDecoder {
    var unavailable = true
    func allowDecoding() { unavailable = false }
    func decode(_ url: URL) async throws -> DecodedCapture {
        if unavailable { throw CaptureError.decodeFailed("Device decoder unavailable") }
        return try await decodeCaptureToEnd(url)
    }
}

@Test func interruptedVerificationCanResumeWithoutLosingVideoOrDuplicatingTheGap() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let clock = VirtualCaptureClock()
    let camera = FixtureCamera(url: try fixtureURL(), duration: CMTime(value: 1, timescale: 1), clock: clock)
    let decoder = TemporarilyUnavailableDecoder()
    let engine = CaptureEngine(source: camera, clock: clock, sink: DiscardingSink(),
                               decodeSegment: { try await decoder.decode($0) })
    _ = try await engine.prepare(CapturePreset(width: 1280, height: 720), microphone: .denied)
    try await engine.start(sessionID: "foreground-verification", folder: folder)
    try await camera.waitUntilFinished()
    await #expect(throws: CaptureError.self) { try await engine.interrupt(reason: .backgrounded) }
    await #expect(throws: CaptureError.self) { try await engine.resume() }
    #expect(engine.status.phase == .paused)
    #expect(engine.status.gaps.isEmpty)
    await decoder.allowDecoding()
    clock.advance(by: CMTimeSubtract(CMTime(value: 5, timescale: 1), clock.now()))
    try await engine.resume()
    try await camera.waitUntilFinished()
    let saved = try await engine.stop()
    #expect(saved.gaps == [SessionGap(startMs: 1000, endMs: 5000, reason: .backgrounded)])
    #expect(saved.segments.map(\.finalized) == [true, true])
    for part in saved.segments {
        let decoded = try await decodeCaptureToEnd(folder.appendingPathComponent(part.file.path))
        #expect(decoded.videoFrames == 30)
    }
}

private struct SessionSink: RecordingSink {
    let store: SessionStore

    func saveRecording(sessionID: String, recording: SessionRecording, marks: [SessionMark]) async throws {
        try await store.saveCapture(recording, marks: marks, for: sessionID)
    }
}

private struct LateFixture: CaptureSource {
    let camera: FixtureCamera
    let clock: VirtualCaptureClock
    let mode = SessionRecordingMode.simulatorFixture
    let label = "Late synthetic camera"
    var delay = CMTime(value: 9, timescale: 1)

    func prepare(preset: CapturePreset, microphone: SessionRecordingMicrophone) async throws -> CaptureSourceFormat {
        try await camera.prepare(preset: preset, microphone: microphone)
    }

    func start(at time: CMTime, onSample: @escaping @Sendable (CaptureSample) throws -> Void,
               onFailure: @escaping @Sendable (any Error) -> Void) async throws {
        clock.advance(by: delay)
        try await camera.start(at: CMTimeAdd(time, delay), onSample: onSample, onFailure: onFailure)
    }

    func stop() async { await camera.stop() }
}

@Test(arguments: [false, true])
func delayedCameraRecordsGapsWithoutPaddingTheOriginals(fractional: Bool) async throws {
    let frames = fractional ? 10 : 30
    let durationMs = fractional ? 333 : 1_000
    let delay = CMTime(value: fractional ? 90_004 : 90_000, timescale: 10_000)
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try SessionStore(root: root)
    let sample = MediaFixtureCatalog.repository().root.appendingPathComponent("spec/fixtures/sample/jon-vs-alex.session.json")
    var draft = try ContractCodec.decode(SessionDocument.self, from: Data(contentsOf: sample))
    draft.id = "delayed"
    draft.match?.log = []
    draft.marks = nil
    draft.exports = nil
    draft.original = .init(state: .recording)
    try await store.create(draft)
    let folder = try await MediaLibrary(store: store).recordingFolder(sessionID: draft.id)
    let clock = VirtualCaptureClock()
    let camera = FixtureCamera(url: try fixtureURL(), duration: CMTime(value: Int64(frames), timescale: 30), clock: clock)
    let engine = CaptureEngine(source: LateFixture(camera: camera, clock: clock, delay: delay), clock: clock, sink: SessionSink(store: store))
    try await engine.prepare(CapturePreset(width: 1280, height: 720), microphone: .denied)
    try await engine.start(sessionID: "delayed", folder: folder)
    try await camera.waitUntilFinished()
    try await engine.interrupt(reason: .backgrounded)
    clock.advance(by: CMTimeSubtract(CMTime(value: 20, timescale: 1), clock.now()))
    try await engine.resume()
    try await camera.waitUntilFinished()
    _ = try engine.markPoint()
    let saved = try await engine.stop()
    let snapshot = try CaptureJournal.open(url: folder.appendingPathComponent("capture-journal.json")).snapshot()
    #expect(snapshot.recording == saved)
    #expect(snapshot.marks?.last?.tMs == 29_000 + durationMs)
    let reopened = try SessionStore(root: root)
    let document = try await reopened.load(draft.id)
    #expect(document.recording == saved)
    #expect(document.original?.state == .savedWithGaps)
    #expect(document.marks?.last?.tMs == 29_000 + durationMs)
    let recovered = try #require(try await RecoveryScanner(root: root).scan().first)
    #expect(recovered.recording.gaps == saved.gaps)
    #expect(recovered.recording.segments.map(\.startMs) == [9000, 29000])
    let export = LocalExportService(store: reopened)
    await #expect(throws: LocalExportError.noPlayableSegment) {
        try await export.export(sessionID: "delayed", range: .init(fromMs: 8_000, toMs: 9_500))
    }
    let clip = try await export.export(sessionID: draft.id, range: .init(fromMs: 29_000, toMs: 29_000 + durationMs))
    #expect(clip.videoFrames == frames)
    #expect(saved.segments.map(\.startMs) == [9_000, 29_000])
    #expect(saved.segments.map(\.durationMs) == [durationMs, durationMs])
    #expect(saved.durationMs == 29_000 + durationMs)
    #expect(saved.gaps == [
        .init(startMs: 0, endMs: 9_000, reason: .other),
        .init(startMs: 9_000 + durationMs, endMs: 20_000, reason: .backgrounded),
        .init(startMs: 20_000, endMs: 29_000, reason: .other)
    ])
    for segment in saved.segments {
        let url = folder.appendingPathComponent(segment.file.path)
        let decoded = try await decodeCaptureToEnd(url)
        #expect(decoded.videoFrames == frames)
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try #require(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
        reader.add(output)
        try #require(reader.startReading())
        for index in 0..<frames {
            let sample = try #require(output.copyNextSampleBuffer())
            #expect(CMSampleBufferGetImageBuffer(sample) != nil)
            #expect(CMSampleBufferGetPresentationTimeStamp(sample) == CMTime(value: Int64(index), timescale: 30))
        }
        #expect(output.copyNextSampleBuffer() == nil)
        #expect(reader.status == .completed)
    }
}

@Test(.timeLimit(.minutes(1))) func interruptionBeforeFirstPictureCanResumeWithoutAPhantomSegment() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let clock = VirtualCaptureClock()
    let camera = FixtureCamera(url: try fixtureURL(), duration: CMTime(value: 1, timescale: 1), clock: clock)
    camera.injectFailure(at: .zero, failure: .interrupted)
    let engine = CaptureEngine(source: camera, clock: clock, sink: DiscardingSink())
    try await engine.prepare(CapturePreset(width: 1280, height: 720), microphone: .denied)
    try await engine.start(sessionID: "empty-start", folder: folder)
    for await status in engine.statuses where status.phase == .paused { break }
    clock.advance(by: CMTime(value: 5, timescale: 1))
    try await engine.resume()
    try await camera.waitUntilFinished()
    let saved = try await engine.stop()
    #expect(saved.segments.map(\.startMs) == [5000])
    #expect(saved.segments.allSatisfy { $0.finalized })
    #expect(saved.gaps == [.init(startMs: 0, endMs: 5000, reason: .interruption)])
    #expect(saved.durationMs == 6000)
}
