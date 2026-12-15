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
    #expect(interrupted.interruption == CaptureInterruption(startMs: 3000, reason: .interruption, segmentFinalized: true))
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

/// Fixture pictures put on the session clock by the camera's own timeline, `wait` after Record.
private final class ExposureWaitSource: CaptureSource, @unchecked Sendable {
    let mode = SessionRecordingMode.simulatorFixture
    let label = "Synthetic camera with an exposure wait"
    private let camera: FixtureCamera
    private let wait: CMTime
    private let lock = NSLock()
    private var timeline: CameraSampleTimeline?

    init(camera: FixtureCamera, wait: CMTime) { self.camera = camera; self.wait = wait }

    func prepare(preset: CapturePreset, microphone: SessionRecordingMicrophone) async throws -> CaptureSourceFormat {
        try await camera.prepare(preset: preset, microphone: microphone)
    }

    func start(at time: CMTime, onSample: @escaping @Sendable (CaptureSample) throws -> Void,
               onFailure: @escaping @Sendable (any Error) -> Void) async throws {
        let boundary = CMTime(value: 100, timescale: 1)
        lock.withLock { timeline = CameraSampleTimeline(recordingBoundary: boundary, segmentStart: time) }
        try await camera.start(at: CMTimeAdd(boundary, wait), onSample: { [self] sample in
            let captured = CMSampleBufferGetPresentationTimeStamp(sample.buffer)
            guard let offset = lock.withLock({ timeline?.offset(for: captured, mediaType: sample.mediaType) }) else { return }
            try onSample(CaptureSample(buffer: retimeCaptureSample(sample.buffer, offset: offset), mediaType: sample.mediaType))
        }, onFailure: onFailure)
    }

    func stop() async { await camera.stop() }
}

/// 17 ms is what an unbroken phone recording measured. It was listed as "Saved with gaps", its saved screen
/// said "Stopped at 0:00 · not saved", and a clip from 0:00 could not be exported.
@Test(arguments: [(17, [SessionGap](), SessionOriginalStateState.saved),
                  (40, [SessionGap(startMs: 0, endMs: 40, reason: .other)], .savedWithGaps)])
func onlyAWaitThatMissedAPictureIsSavedAsAGap(waitMs: Int, gaps: [SessionGap], state: SessionOriginalStateState) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try SessionStore(root: root)
    let sample = MediaFixtureCatalog.repository().root.appendingPathComponent("spec/fixtures/sample/jon-vs-alex.session.json")
    var draft = try ContractCodec.decode(SessionDocument.self, from: Data(contentsOf: sample))
    draft.id = "exposure-wait"
    draft.match?.log = []
    draft.marks = nil
    draft.exports = nil
    draft.original = .init(state: .recording)
    try await store.create(draft)
    let folder = try await MediaLibrary(store: store).recordingFolder(sessionID: draft.id)
    let clock = VirtualCaptureClock()
    let camera = FixtureCamera(url: try fixtureURL(), duration: CMTime(value: 1, timescale: 1), clock: clock)
    let source = ExposureWaitSource(camera: camera, wait: CMTime(value: Int64(waitMs), timescale: 1000))
    let engine = CaptureEngine(source: source, clock: clock, sink: SessionSink(store: store))
    try await engine.prepare(CapturePreset(width: 1280, height: 720), microphone: .denied)
    try await engine.start(sessionID: draft.id, folder: folder)
    try await camera.waitUntilFinished()
    #expect(engine.status.gaps == gaps, "the recording screen lists the same gaps")
    let saved = try await engine.stop()
    #expect(saved.gaps == gaps)
    #expect(saved.segments.map(\.startMs) == [gaps.first?.endMs ?? 0])
    #expect(try await store.load(draft.id).original?.state == state)
    if gaps.isEmpty {
        let clip = try await LocalExportService(store: store).export(sessionID: draft.id, range: .init(fromMs: 0, toMs: 500))
        #expect(clip.videoFrames == 15)
    }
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

private final class WriterStartFault: @unchecked Sendable {
    private let lock = NSLock()
    private var injected = false

    func start(_ writer: AVAssetWriter, at url: URL, preserve: Bool) -> Bool {
        lock.withLock {
            if injected { return writer.startWriting() }
            injected = true
            #expect(FileManager.default.fileExists(atPath: url.path))
            if preserve {
                do { try Data("preserve".utf8).write(to: url) }
                catch { Issue.record(error) }
            }
            return false
        }
    }
}

@Test(.timeLimit(.minutes(1)), arguments: ["empty", "bytes", "dangling"])
func resumeAfterWriterFailsWithAnOpenFile(leftover: String) async throws {
    let preserve = leftover == "bytes"
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("originals/segment-0.mp4")
    let clock = VirtualCaptureClock()
    let camera = FixtureCamera(url: try fixtureURL(), duration: CMTime(value: 1, timescale: 1), clock: clock)
    let fault = WriterStartFault()
    let engine = CaptureEngine(source: camera, clock: clock, sink: DiscardingSink(),
        startWriting: { fault.start($0, at: url, preserve: preserve) }, decodeSegment: { try await decodeCaptureToEnd($0) })
    try await engine.prepare(CapturePreset(width: 1280, height: 720), microphone: .denied)
    try await engine.start(sessionID: "failed-writer", folder: folder)
    for await status in engine.statuses where status.phase == .paused { break }
    #expect(FileManager.default.fileExists(atPath: url.path) == preserve)
    if leftover == "dangling" {
        try FileManager.default.createSymbolicLink(atPath: url.path, withDestinationPath: "missing.mp4")
    }
    clock.advance(by: CMTime(value: 5, timescale: 1))
    try await engine.resume()
    try await camera.waitUntilFinished()
    let saved = try await engine.stop()
    #expect(saved.segments.map(\.startMs) == [5000])
    #expect(saved.gaps == [.init(startMs: 0, endMs: 5000, reason: .cameraError)])
    let resumed = try #require(saved.segments.first)
    #expect(try await decodeCaptureToEnd(folder.appendingPathComponent(resumed.file.path)).videoFrames == 30)
    if leftover == "dangling" {
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: url.path) == "missing.mp4")
    }
    if preserve {
        #expect(resumed.file.path != "originals/segment-0.mp4")
        #expect(try Data(contentsOf: url) == Data("preserve".utf8))
    }
}

private actor RetainingCamera: CaptureSource {
    let mode = SessionRecordingMode.simulatorFixture
    let label = "Synthetic retained delivery"
    private let camera: FixtureCamera
    private var oldSample: (@Sendable (CaptureSample) throws -> Void)?
    private var oldFailure: (@Sendable (any Error) -> Void)?
    private let interruptOnStart: Bool
    init(camera: FixtureCamera, interruptOnStart: Bool = true) {
        self.camera = camera
        self.interruptOnStart = interruptOnStart
    }

    func prepare(preset: CapturePreset, microphone: SessionRecordingMicrophone) async throws -> CaptureSourceFormat {
        try await camera.prepare(preset: preset, microphone: microphone)
    }

    func start(at time: CMTime, onSample: @escaping @Sendable (CaptureSample) throws -> Void,
               onFailure: @escaping @Sendable (any Error) -> Void) async throws {
        guard let oldSample, let oldFailure else {
            self.oldSample = onSample
            self.oldFailure = onFailure
            if interruptOnStart { onFailure(CaptureSourceFailure.interrupted) }
            return
        }
        try await camera.start(at: time, onSample: { sample in
            try oldSample(sample)
            oldFailure(CaptureSourceFailure.interrupted)
            try onSample(sample)
        }, onFailure: onFailure)
    }
    func stop() async { await camera.stop() }
}

@Test(.timeLimit(.minutes(1))) func staleDeliveryCannotWriteOrPauseAReusedSegmentIndex() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let clock = VirtualCaptureClock()
    let camera = FixtureCamera(url: try fixtureURL(), duration: CMTime(value: 1, timescale: 1), clock: clock)
    let engine = CaptureEngine(source: RetainingCamera(camera: camera), clock: clock, sink: DiscardingSink())
    try await engine.prepare(CapturePreset(width: 1280, height: 720), microphone: .denied)
    try await engine.start(sessionID: "reused", folder: folder)
    for await status in engine.statuses where status.phase == .paused { break }
    clock.advance(by: CMTime(value: 2, timescale: 1))
    try await engine.resume()
    try await camera.waitUntilFinished()
    let saved = try await engine.stop()
    #expect(saved.segments.map(\.startMs) == [2000])
    #expect(saved.gaps == [.init(startMs: 0, endMs: 2000, reason: .interruption)])
    #expect(try await decodeCaptureToEnd(folder.appendingPathComponent("originals/segment-0.mp4")).videoFrames == 30)
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true])
func emptyInterruptionRetriesJournalWithdrawal(resume: Bool) async throws {
    let files = FileManager.default
    let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? files.removeItem(at: folder) }
    let clock = VirtualCaptureClock()
    let camera = FixtureCamera(url: try fixtureURL(), duration: CMTime(value: 1, timescale: 1), clock: clock)
    let source = RetainingCamera(camera: camera, interruptOnStart: false)
    let engine = CaptureEngine(source: source, clock: clock, sink: DiscardingSink())
    try await engine.prepare(CapturePreset(width: 1280, height: 720), microphone: .denied)
    try await engine.start(sessionID: "empty-fault", folder: folder)
    let wal = folder.appendingPathComponent("capture-journal.json")
    let copy = folder.appendingPathComponent("retained.json")
    try files.moveItem(at: wal, to: copy)
    try files.createDirectory(at: wal, withIntermediateDirectories: false)
    await #expect(throws: CaptureJournalError.self) { try await engine.interrupt(reason: .backgrounded) }
    await #expect(throws: CaptureJournalError.self) { try await engine.resume() }
    await #expect(throws: CaptureJournalError.self) { try await engine.stop() }
    #expect(engine.status.phase == .paused)
    #expect(engine.status.interruption?.segmentFinalized == false)
    #expect(engine.status.savedThrough == nil)
    try files.removeItem(at: wal)
    try files.moveItem(at: copy, to: wal)
    clock.advance(by: CMTime(value: 5, timescale: 1))
    if resume {
        try await engine.resume()
        try await camera.waitUntilFinished()
        let saved = try await engine.stop()
        #expect(saved.gaps == [.init(startMs: 0, endMs: 5000, reason: .backgrounded)])
        #expect(saved.segments.map(\.startMs) == [5000])
        let part = try #require(saved.segments.first)
        #expect(part.finalized)
        #expect(try await decodeCaptureToEnd(folder.appendingPathComponent(part.file.path)).videoFrames == 30)
    } else {
        await #expect(throws: CaptureError.noVideo) { try await engine.stop() }
        let snapshot = try CaptureJournal.open(url: wal).snapshot()
        #expect(snapshot.segments.isEmpty)
        #expect(!snapshot.finished)
    }
}
