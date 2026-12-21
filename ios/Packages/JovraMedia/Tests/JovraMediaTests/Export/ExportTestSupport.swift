import AVFoundation
import CryptoKit
import Foundation
import JovraBenchmark
import JovraCore
import JovraMedia
import Testing

/// The sample match (spec/fixtures/sample/jon-vs-alex.session.json) without the records that would refer to media
/// a test does not record.
func exportFixtureSession() throws -> SessionDocument {
    let path = MediaFixtureCatalog.repository().root.appendingPathComponent("spec/fixtures/sample/jon-vs-alex.session.json")
    var document = try ContractCodec.decode(SessionDocument.self, from: Data(contentsOf: path))
    document.marks = nil; document.voiceNotes = nil; document.comparisons = nil; document.derivedValues = nil
    return document
}

/// Records the synthetic fixture camera (with its tone, microphone granted) into the session through the capture
/// engine, the way the app does.
func captureFixture(store: SessionStore, id: String,
                    duration: CMTime = CMTime(value: 2, timescale: 1),
                    resumeAtFiveSeconds: Bool = false) async throws -> SessionRecording {
    let catalog = MediaFixtureCatalog.repository()
    let truth = try catalog.truth(id: "fixtureCamera/fixture-camera")
    let clock = VirtualCaptureClock()
    let camera = FixtureCamera(url: try catalog.mediaURL(for: truth), duration: duration, clock: clock)
    let engine = CaptureEngine(source: camera, clock: clock, sink: ExportCaptureSink(store: store))
    _ = try await engine.prepare(CapturePreset(width: 1280, height: 720), microphone: .granted)
    try await engine.start(sessionID: id, folder: MediaLibrary(store: store).recordingFolder(sessionID: id))
    try await camera.waitUntilFinished()
    if resumeAtFiveSeconds {
        try await engine.pause()
        clock.advance(by: CMTimeSubtract(CMTime(value: 5, timescale: 1), clock.now()))
        try await engine.resume()
        try await camera.waitUntilFinished()
    }
    return try await engine.stop()
}

/// SHA-256 of every encoded (undecoded) video sample in the file: equal hashes mean copied samples.
func encodedVideoSamples(_ url: URL) async throws -> Set<String> {
    let asset = AVURLAsset(url: url)
    let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    reader.add(output)
    #expect(reader.startReading())
    var hashes = Set<String>()
    while let sample = output.copyNextSampleBuffer() {
        guard let buffer = CMSampleBufferGetDataBuffer(sample) else { continue }
        let length = CMBlockBufferGetDataLength(buffer)
        var bytes = Data(count: length)
        _ = bytes.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(buffer, atOffset: 0, dataLength: length, destination: $0.baseAddress!) }
        hashes.insert(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
    }
    return hashes
}

private actor ExportCaptureSink: RecordingSink {
    let store: SessionStore
    init(store: SessionStore) { self.store = store }
    func saveRecording(sessionID: String, recording: SessionRecording, marks: [SessionMark]) async throws {
        try await store.saveCapture(recording, marks: marks, for: sessionID)
    }
}
