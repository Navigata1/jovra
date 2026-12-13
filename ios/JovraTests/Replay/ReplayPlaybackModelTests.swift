import AVFoundation
import JovraCore
import JovraMedia
import XCTest
@testable import Jovra

final class ReplayPlaybackModelTests: XCTestCase {
    @MainActor
    func testSavedTurnFollowsReopenedPictureAndFallbackWithoutChangingTime() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        let source = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let id = try await library.importFile(source, playerName: "P")
        let model = ReplayPlaybackModel(sampleMedia: nil)
        let fallback = ReplayPlaybackModel(sampleMedia: nil, openController: { _, _ in
            throw PlaybackOpenError.variableFrameRate
        })
        for angle in [90, 180, 270, 0] {
            _ = try await library.rotateImport(id)
            await model.open(library: library, session: id)
            let document = try XCTUnwrap(model.document)
            let entry = LibraryEntry(document: document, bytes: nil)
            XCTAssertEqual(entry.posterRotation?.rawValue, angle)
            XCTAssertEqual(model.clockwiseDegrees, angle)
            XCTAssertEqual(model.state, .ready)
            await model.seek(toSessionMs: 1000)
            XCTAssertEqual(model.controller?.currentFrame, 30)
            XCTAssertEqual(model.clockwiseDegrees, angle)
            model.close()
            XCTAssertEqual(model.clockwiseDegrees, 0)
            await fallback.open(library: library, session: id)
            XCTAssertNotNil(fallback.fallbackPlayer)
            XCTAssertEqual(fallback.clockwiseDegrees, angle)
            fallback.close()
        }
    }

    @MainActor
    func testSavedCaptureOpensOnTheFrameAccuratePlayerWithoutChangingTheOriginal() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        let source = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let clock = VirtualCaptureClock()
        let camera = FixtureCamera(url: source, duration: CMTime(value: 4, timescale: 1), clock: clock)
        let capture = NativeCaptureCoordinator(library: library, source: camera, clock: clock)
        try await capture.prepare(seed: ReplayFixtures.seed(), preset: .init(width: 1280, height: 720), microphone: .denied)
        try await capture.start(); try await camera.waitUntilFinished(); try await capture.stop()
        let id = try XCTUnwrap(capture.sessionID)
        let recording = try XCTUnwrap(capture.savedRecording)
        let original = try await library.fileURL(id, relativePath: recording.segments[0].file.path)
        let bytes = try Data(contentsOf: original)
        let model = ReplayPlaybackModel(sampleMedia: nil)
        await model.open(library: library, session: id)
        XCTAssertEqual(model.state, .ready)
        let controller = try XCTUnwrap(model.controller)
        XCTAssertEqual(controller.frameCount, 120, "4 s at 30 fps")
        XCTAssertFalse(model.hasCaptionTrack, "the fixture camera writes no caption track")
        XCTAssertEqual(model.sessionMs(atFrame: 30), recording.segments[0].startMs + 1_000)
        XCTAssertEqual(model.frame(atSessionMs: recording.segments[0].startMs + 2_000), 60)
        await controller.step(byCount: 1)
        XCTAssertEqual(controller.currentFrame, 1)
        await model.seek(toSessionMs: recording.segments[0].startMs + 1_000)
        XCTAssertEqual(controller.currentFrame, 30)
        XCTAssertEqual(try Data(contentsOf: original), bytes)
        model.close()
        XCTAssertNil(model.controller)
    }

    @MainActor
    func testNoPlayableOriginalIsMissingAndNeverCreatesVideo() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        let id = try await library.createCapture(ReplayFixtures.seed(), mode: .simulatorFixture)
        let model = ReplayPlaybackModel(sampleMedia: nil)
        await model.open(library: library, session: id)
        XCTAssertEqual(model.state, .missing(archived: false))
        XCTAssertNil(model.controller)
        XCTAssertEqual(model.document?.id, id.rawValue, "Scoring still has the loaded session")
    }

    @MainActor
    func testArchiveOnlySessionIsMissingWithItsArchiveNamed() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SessionStore(root: root)
        let id = SessionID(rawValue: UUID().uuidString)
        try await store.create(ReplayFixtures.archiveOnlySession(id: id))
        let model = ReplayPlaybackModel(sampleMedia: nil)
        await model.open(library: try LocalCaptureLibrary(root: root), session: id)
        XCTAssertEqual(model.state, .missing(archived: true))
        XCTAssertNil(model.controller)
    }

    @MainActor
    func testMissingSessionIsASessionErrorNotAMissingVideo() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = ReplayPlaybackModel(sampleMedia: nil)
        await model.open(library: try LocalCaptureLibrary(root: root), session: SessionID(rawValue: UUID().uuidString))
        XCTAssertEqual(model.state, .sessionUnavailable)
    }

    @MainActor
    func testDemoSessionPlaysTheBundledSampleVideoOnTheSessionClock() async throws {
        let catalog = try XCTUnwrap(ReplayPlaybackModel.bundledSampleMedia())
        guard case .available = catalog.availability(mediaID: "sample-media.jon-vs-alex") else {
            throw XCTSkip("This build was made without its sample video (JOVRA_SKIP_SAMPLE_MEDIA)")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        try await library.installSampleContent(BundledSampleLibrary.load())
        let model = ReplayPlaybackModel(sampleMedia: catalog)
        await model.open(library: library, session: SessionID(rawValue: "b75c57d3-04df-5b4d-b969-32ed5cbfd97a"))
        XCTAssertEqual(model.state, .ready)
        XCTAssertTrue(model.isSample)
        let controller = try XCTUnwrap(model.controller)
        XCTAssertEqual(controller.frameCount, 194_400, "54:00 at 60 fps (sample truth)")
        XCTAssertEqual(model.frame(atSessionMs: 1_103_730), 66_223, "1,103.73 s × 60 fps = 66,223.8: frame 66,223 is on screen when Point 42 starts")
    }

    #if targetEnvironment(simulator)
    /// Uses the rendered import fixture, as the Files import UI suite does. Both Replay sheet paths
    /// pause through this method while keeping the player and its original available after dismissal.
    @MainActor
    func testPresentingReviewPausesTheVariableRatePlayerWithoutClosingIt() async throws {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        struct FixtureLocation: Decodable {
            struct Media: Decodable { let path: String }
            let media: Media
        }
        let truth = repository.appendingPathComponent("spec/fixtures/media/import/hevc-720p30-vfr.truth.json")
        let location = try JSONDecoder().decode(FixtureLocation.self, from: Data(contentsOf: truth))
        let fixture = repository.appendingPathComponent(location.media.path)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        let id = try await library.importFile(fixture, playerName: "Sample player")
        let model = ReplayPlaybackModel(sampleMedia: nil)
        await model.open(library: library, session: id)
        defer { model.close() }
        XCTAssertNil(model.controller)
        let player = try XCTUnwrap(model.fallbackPlayer)
        player.playImmediately(atRate: 1)
        XCTAssertGreaterThan(player.rate, 0)
        model.pause()
        XCTAssertEqual(player.rate, 0)
        XCTAssertTrue(model.fallbackPlayer === player)
        XCTAssertEqual(model.state, .ready)
    }
    #endif

    /// Legacy QuickTime text has no selectable group, so it cannot provide interactive CC.
    @MainActor
    func testLegacyTextWithoutASelectableGroupDoesNotOfferCC() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let captioned = try await CaptionMovieFixture.write(to: folder.appendingPathComponent("captioned.mov"))
        let source = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let hasCaptions = await ReplayCaptions.hasCaptionTrack(captioned)
        let plainHasCaptions = await ReplayCaptions.hasCaptionTrack(source)
        XCTAssertFalse(hasCaptions, "a legacy text track is not a selectable CC group")
        XCTAssertFalse(plainHasCaptions)
    }
}

/// Sessions and media the replay tests build. All synthetic, labelled Sample.
enum ReplayFixtures {
    static func seed() -> CaptureSessionSeed {
        .init(title: "Actual replay original", players: [
            .init(id: "a", displayName: "Jon", handedness: .unknown, backhand: .unknown, isSelf: true),
            .init(id: "b", displayName: "Alex", handedness: .unknown, backhand: .unknown, isSelf: false)
        ], format: .init(presetId: .bestOf1, setsToWin: .value1, gameScoring: .ad,
                        set: .tiebreakSet(.init(games: 6, tiebreakAt: 6, tiebreak: .init(points: 7))), lets: .let),
            toss: .init(firstServer: "a", startingEnds: .init(A: .near, B: .far)))
    }

    /// An archive-only session (reviewed in draft #476): the original lives in the archive, not on this iPhone.
    static func archiveOnlySession(id: SessionID, log: [SessionLogEvent] = []) -> SessionDocument {
        let timestamp = "2026-09-15T12:00:00Z"
        let segment = SessionSegment(
            id: "segment-0", index: 0, file: .init(path: "originals/segment-000.mp4", mimeType: "video/mp4"),
            startMs: 0, durationMs: 60_000, frameRate: .init(num: 60, den: 1),
            width: 640, height: 360, codec: .h264, hasAudio: false, finalized: true)
        return .init(
            schemaVersion: .current, id: id.rawValue, sport: .value, createdAt: timestamp, updatedAt: timestamp,
            title: "Archive-only fixture", sample: .init(synthetic: true, generator: "JOVRAReplayTests"),
            sessionKind: .match, capturePurpose: .match, players: [
                .init(id: "a", displayName: "Jon", handedness: .unknown, backhand: .unknown, isSelf: true),
                .init(id: "b", displayName: "Alex", handedness: .unknown, backhand: .unknown, isSelf: false),
            ], sides: .init(A: ["a"], B: ["b"]),
            match: .init(
                format: .init(presetId: .bestOf1, setsToWin: .value1, gameScoring: .ad,
                              set: .tiebreakSet(.init(games: 6, tiebreakAt: 6, tiebreak: .init(points: 7))), lets: .let),
                toss: .init(firstServer: "a", startingEnds: .init(A: .near, B: .far)), log: log),
            recording: .init(mode: .simulatorFixture, durationMs: 60_000, segments: [segment], gaps: [],
                             microphone: .notRequested, mediaAvailable: false),
            marks: [], annotations: [], analysis: .init(state: .notRequested, runs: []), review: .init(state: .notStarted),
            archive: .init(state: .backedUp, copy: .original, provider: .value, manifest: "archive/manifest.json", backedUpAt: timestamp),
            storage: .init(originals: .archivedOnly, includeInDeviceBackup: false),
            exports: [], original: .init(state: .archiveOnly))
    }
}

/// A synthetic QuickTime movie with one tx3g caption track ("Sample caption"), written on the fly so no media is
/// committed.
enum CaptionMovieFixture {
    static func write(to url: URL) async throws -> URL {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        var format: CMFormatDescription?
        let colour: [CFString: Int] = [kCMTextFormatDescriptionColor_Red: 255, kCMTextFormatDescriptionColor_Green: 255,
                                       kCMTextFormatDescriptionColor_Blue: 255, kCMTextFormatDescriptionColor_Alpha: 255]
        let extensions: [CFString: Any] = [
            kCMTextFormatDescriptionExtension_DisplayFlags: 0,
            kCMTextFormatDescriptionExtension_BackgroundColor: colour,
            kCMTextFormatDescriptionExtension_DefaultTextBox: [kCMTextFormatDescriptionRect_Top: 0, kCMTextFormatDescriptionRect_Left: 0,
                                                               kCMTextFormatDescriptionRect_Bottom: 60, kCMTextFormatDescriptionRect_Right: 320],
            kCMTextFormatDescriptionExtension_DefaultStyle: [kCMTextFormatDescriptionStyle_StartChar: 0, kCMTextFormatDescriptionStyle_EndChar: 0,
                                                             kCMTextFormatDescriptionStyle_Font: 1, kCMTextFormatDescriptionStyle_FontFace: 0,
                                                             kCMTextFormatDescriptionStyle_FontSize: 18,
                                                             kCMTextFormatDescriptionStyle_ForegroundColor: colour] as [CFString: Any],
            kCMTextFormatDescriptionExtension_HorizontalJustification: 1,
            kCMTextFormatDescriptionExtension_VerticalJustification: -1,
            kCMTextFormatDescriptionExtension_FontTable: ["1": "Helvetica"],
        ]
        let status = CMFormatDescriptionCreate(allocator: nil, mediaType: kCMMediaType_Text, mediaSubType: kCMTextFormatType_3GText,
                                               extensions: extensions as CFDictionary, formatDescriptionOut: &format)
        guard status == noErr, let format else { throw CocoaError(.fileWriteUnknown) }
        let input = AVAssetWriterInput(mediaType: .text, outputSettings: nil, sourceFormatHint: format)
        input.expectsMediaDataInRealTime = false
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        let text = Array("Sample caption".utf8)
        var bytes: [UInt8] = [UInt8(text.count >> 8), UInt8(text.count & 0xff)] + text
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes.count, blockAllocator: nil,
                                           customBlockSource: nil, offsetToData: 0, dataLength: bytes.count, flags: 0, blockBufferOut: &block)
        guard let block else { throw CocoaError(.fileWriteUnknown) }
        CMBlockBufferReplaceDataBytes(with: &bytes, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes.count)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 2, timescale: 1), presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var size = bytes.count
        var sample: CMSampleBuffer?
        CMSampleBufferCreate(allocator: nil, dataBuffer: block, dataReady: true, makeDataReadyCallback: nil, refcon: nil,
                             formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                             sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
        guard let sample, input.append(sample) else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        return url
    }
}
