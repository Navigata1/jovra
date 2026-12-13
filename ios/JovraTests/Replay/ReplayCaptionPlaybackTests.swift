// Xcode 16 imports asynchronous AVFoundation caption groups without concurrency annotations.
@preconcurrency import AVFoundation
import JovraCore
import JovraMedia
import XCTest
@testable import Jovra

/// Real synthetic video + embedded timed text, imported through the same service as Files.
final class ReplayCaptionPlaybackTests: XCTestCase {
    @MainActor
    func testVariableRateImportKeepsItsEmbeddedCaptionsAvailableAndSelectable() async throws {
        try await checkCaptionedImport(variableRate: true)
    }

    @MainActor
    func testConstantRateImportRetainsItsEmbeddedCaptionControls() async throws {
        try await checkCaptionedImport(variableRate: false)
    }

    @MainActor
    func testLegacyNonselectableTextDoesNotAdvertiseInteractiveCaptions() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = try await Self.video(at: folder.appendingPathComponent("video.mov"), variableRate: false)
        let text = try await CaptionMovieFixture.write(to: folder.appendingPathComponent("text.mov"))
        let composition = AVMutableComposition()
        for (source, type) in [(video, AVMediaType.video), (text, .text)] {
            let asset = AVURLAsset(url: source)
            let loaded = try await asset.loadTracks(withMediaType: type)
            let track = try XCTUnwrap(loaded.first)
            let range = try await track.load(.timeRange)
            let destination = try XCTUnwrap(composition.addMutableTrack(withMediaType: type,
                preferredTrackID: kCMPersistentTrackID_Invalid))
            try destination.insertTimeRange(range, of: track, at: .zero)
        }
        let legacy = folder.appendingPathComponent("legacy.mov")
        let exporter = try XCTUnwrap(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough))
        exporter.outputURL = legacy
        exporter.outputFileType = .mov
        await exporter.export()
        guard exporter.status == .completed else { throw exporter.error ?? CocoaError(.fileWriteUnknown) }
        let library = try LocalCaptureLibrary(root: folder.appendingPathComponent("library"))
        let id = try await library.importFile(legacy, playerName: "Synthetic player")
        let model = ReplayPlaybackModel(sampleMedia: nil)
        await model.open(library: library, session: id)
        defer { model.close() }
        let item = try XCTUnwrap(model.controller?.player.currentItem)
        let tracks = try await item.asset.loadTracks(withMediaCharacteristic: .legible)
        let group = try await item.asset.loadMediaSelectionGroup(for: .legible)
        XCTAssertFalse(tracks.isEmpty, "this is the legacy track the earlier test counted as CC")
        XCTAssertNil(group, "the legacy track cannot be selected on the playable item")
        XCTAssertFalse(model.hasCaptionTrack, "do not offer a CC toggle that cannot select anything")
    }

    @MainActor
    func testLatestPreferenceWinsAndClosedPlayersCannotApplyLateCaptionReplies() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = try await Self.video(at: folder.appendingPathComponent("video.mov"), variableRate: true)
        let captioned = try await Self.mux(video: video, variableRate: true, at: folder.appendingPathComponent("captioned.mov"))
        let library = try LocalCaptureLibrary(root: folder.appendingPathComponent("library"))
        let captionedID = try await library.importFile(captioned, playerName: "Synthetic player")
        let plainID = try await library.importFile(video, playerName: "Synthetic player")
        let gate = CaptionGroupGate()
        let model = ReplayPlaybackModel(sampleMedia: nil, captionGroupLoader: gate.load)
        defer { gate.release(); model.close() }
        await model.open(library: library, session: captionedID)
        let item = try XCTUnwrap(model.fallbackPlayer?.currentItem)
        let loaded = try await item.asset.loadMediaSelectionGroup(for: .legible)
        let group = try XCTUnwrap(loaded)
        XCTAssertNil(item.currentMediaSelection.selectedMediaOption(in: group))

        gate.arm()
        let staleOn = model.setCaptionsEnabled(true)
        try await waitForHeldReply(gate)
        await model.setCaptionsEnabled(false).value
        gate.release()
        await staleOn.value
        XCTAssertEqual(gate.releasedReplies, 1, "the older backend response really completed")
        XCTAssertNil(item.currentMediaSelection.selectedMediaOption(in: group), "late On must not overwrite Off")

        await model.setCaptionsEnabled(true).value
        await assertSelectedOption(try XCTUnwrap(group.options.first), in: group, on: item)
        XCTAssertNotNil(item.currentMediaSelection.selectedMediaOption(in: group))
        await model.open(library: library, session: plainID)
        XCTAssertFalse(model.hasCaptionTrack)
        await model.open(library: library, session: captionedID)
        let nextItem = try XCTUnwrap(model.fallbackPlayer?.currentItem)
        let nextLoaded = try await nextItem.asset.loadMediaSelectionGroup(for: .legible)
        let nextGroup = try XCTUnwrap(nextLoaded)
        await assertSelectedOption(try XCTUnwrap(nextGroup.options.first), in: nextGroup, on: nextItem)
        XCTAssertNotNil(nextItem.currentMediaSelection.selectedMediaOption(in: nextGroup), "On preference survives an uncaptioned video")

        gate.arm()
        let staleOff = model.setCaptionsEnabled(false)
        try await waitForHeldReply(gate)
        await model.open(library: library, session: plainID)
        let current = try XCTUnwrap(model.fallbackPlayer)
        gate.release()
        await staleOff.value
        XCTAssertEqual(gate.releasedReplies, 2)
        XCTAssertTrue(model.fallbackPlayer === current)
        XCTAssertFalse(model.hasCaptionTrack, "a closed captioned player must not revive CC on the plain video")
        XCTAssertNotNil(nextItem.currentMediaSelection.selectedMediaOption(in: nextGroup), "a closed item must not receive the late selection")
        await model.open(library: library, session: captionedID)
        let offItem = try XCTUnwrap(model.fallbackPlayer?.currentItem)
        let offLoaded = try await offItem.asset.loadMediaSelectionGroup(for: .legible)
        let offGroup = try XCTUnwrap(offLoaded)
        await assertSelectedOption(nil, in: offGroup, on: offItem)
        XCTAssertNil(offItem.currentMediaSelection.selectedMediaOption(in: offGroup), "latest Off preference survives the player change")
    }

    /// Selection dispatch is not the item's published selection. Bind the observation to this exact
    /// reopened item/group, and require readiness as well so an initially empty Off is not its own ACK.
    @MainActor private func assertSelectedOption(_ option: AVMediaSelectionOption?,
                                                in group: AVMediaSelectionGroup, on item: AVPlayerItem,
                                                file: StaticString = #filePath, line: UInt = #line) async {
        let applied = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            item.status == .readyToPlay && item.currentMediaSelection.selectedMediaOption(in: group) == option
        }, object: nil)
        await fulfillment(of: [applied], timeout: 5)
        XCTAssertEqual(item.status, .readyToPlay, file: file, line: line)
        XCTAssertEqual(item.currentMediaSelection.selectedMediaOption(in: group), option, file: file, line: line)
    }

    @MainActor private func waitForHeldReply(_ gate: CaptionGroupGate) async throws {
        for _ in 0..<500 {
            if gate.isHolding { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("actual caption-group response never reached its controlled boundary")
        throw CocoaError(.fileReadUnknown)
    }

    @MainActor
    func testTurnedVideoKeepsTimedTextOnAnIndependentUnturnedTrack() async throws {
        try await checkCaptionedImport(variableRate: false, turns: 1)
        try await checkCaptionedImport(variableRate: true, turns: 2)
    }

    @MainActor private func checkCaptionedImport(variableRate: Bool, turns: Int = 0) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = try await Self.video(at: folder.appendingPathComponent("video.mov"), variableRate: variableRate)
        let captioned = try await Self.mux(video: video, variableRate: variableRate, at: folder.appendingPathComponent("captioned.mov"))
        let hasTrack = await ReplayCaptions.hasCaptionTrack(captioned)
        XCTAssertTrue(hasTrack, "the input must really contain a legible track")
        let available = try await AVURLAsset(url: captioned).loadMediaSelectionGroup(for: .legible)
        XCTAssertFalse(try XCTUnwrap(available).options.isEmpty, "the fixture must provide actual selectable captions")
        let library = try LocalCaptureLibrary(root: folder.appendingPathComponent("library"))
        let id = try await library.importFile(captioned, playerName: "Synthetic player")
        for _ in 0..<turns { _ = try await library.rotateImport(id) }
        let model = ReplayPlaybackModel(sampleMedia: nil)
        await model.open(library: library, session: id)
        defer { model.close() }
        XCTAssertEqual(model.state, .ready)
        if variableRate {
            XCTAssertNil(model.controller, "variable PTS must exercise the actual fallback, not CFR playback")
            XCTAssertNotNil(model.fallbackPlayer)
        } else {
            XCTAssertNotNil(model.controller, "the constant-rate control must keep T14 playback")
            XCTAssertNil(model.fallbackPlayer)
        }
        let player = try XCTUnwrap(model.controller?.player ?? model.fallbackPlayer)
        XCTAssertTrue(model.hasCaptionTrack, "CC must remain available for the playable VFR original")
        let item = try XCTUnwrap(player.currentItem)
        let group = try await item.asset.loadMediaSelectionGroup(for: .legible)
        if turns > 0 {
            let tracks = try await item.asset.loadTracks(withMediaType: .video)
            let matrix = try await XCTUnwrap(tracks.first).load(.preferredTransform)
            XCTAssertEqual(matrix.b, turns == 1 ? 1 : 0)
            XCTAssertEqual(matrix.a, turns == 1 ? 0 : -1)
            let textTracks = try await item.asset.loadTracks(withMediaCharacteristic: .legible)
            let textMatrix = try await XCTUnwrap(textTracks.first).load(.preferredTransform)
            XCTAssertEqual(textMatrix, .identity)
        }
        let captions = try XCTUnwrap(group)
        let option = try XCTUnwrap(captions.options.first)
        // AVPlayerItem.select returns before a newly created VFR player necessarily publishes
        // its selection. Observe the actual item, including the exact option and subsequent Off.
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            item.currentMediaSelection.selectedMediaOption(in: captions) == option
        }, object: nil)
        await model.setCaptionsEnabled(true).value
        await fulfillment(of: [enabled], timeout: 5)
        XCTAssertEqual(item.currentMediaSelection.selectedMediaOption(in: captions), option)
        let disabled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            item.currentMediaSelection.selectedMediaOption(in: captions) == nil
        }, object: nil)
        await model.setCaptionsEnabled(false).value
        await fulfillment(of: [disabled], timeout: 5)
        XCTAssertNil(item.currentMediaSelection.selectedMediaOption(in: captions))

        let plainID = try await library.importFile(video, playerName: "Synthetic player")
        await model.open(library: library, session: plainID)
        XCTAssertEqual(model.state, .ready)
        XCTAssertEqual(model.fallbackPlayer != nil, variableRate)
        XCTAssertFalse(model.hasCaptionTrack, "an uncaptioned next video must not inherit CC availability")
    }

    @MainActor private static func video(at url: URL, variableRate: Bool) async throws -> URL {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
            sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                         kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 360])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let pool = try XCTUnwrap(adaptor.pixelBufferPool)
        for frame in 0..<60 {
            while !input.isReadyForMoreMediaData {
                try Task.checkCancellation()
                try await Task.sleep(for: .milliseconds(1))
            }
            var optional: CVPixelBuffer?
            XCTAssertEqual(CVPixelBufferPoolCreatePixelBuffer(nil, pool, &optional), kCVReturnSuccess)
            let pixel = try XCTUnwrap(optional)
            CVPixelBufferLockBaseAddress(pixel, [])
            memset(CVPixelBufferGetBaseAddress(pixel), 70, CVPixelBufferGetDataSize(pixel))
            CVPixelBufferUnlockBaseAddress(pixel, [])
            // Thirty frames at 60fps followed by thirty at 20fps: fixed nominal metadata cannot hide VFR.
            let ticks = variableRate ? (frame < 30 ? frame * 10 : 300 + (frame - 30) * 30) : frame * 20
            XCTAssertTrue(adaptor.append(pixel, withPresentationTime: CMTime(value: Int64(ticks), timescale: 600)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return url
    }

    @MainActor private static func mux(video: URL, variableRate: Bool, at url: URL) async throws -> URL {
        #if os(macOS)
        // The existing repository media-fixture toolchain provides FFmpeg. AVAssetWriter's legacy
        // text fixture is not selectable CC; mux an actual mov_text subtitle track instead.
        let subtitle = url.deletingPathExtension().appendingPathExtension("srt")
        try "1\n00:00:00,000 --> 00:00:02,000\nSynthetic caption\n".write(to: subtitle, atomically: true, encoding: .utf8)
        let log = url.deletingPathExtension().appendingPathExtension("ffmpeg.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let output = try FileHandle(forWritingTo: log)
        defer { try? output.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["ffmpeg", "-v", "error", "-i", video.path, "-i", subtitle.path,
                             "-map", "0:v:0", "-map", "1:s:0", "-c:v", "copy", "-c:s", "mov_text",
                             "-metadata:s:s:0", "language=eng", "-movflags", "+faststart", url.path]
        process.standardError = output
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        let deadline = Date.now.addingTimeInterval(15)
        while process.isRunning, Date.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        guard !process.isRunning else { process.terminate(); throw CocoaError(.fileWriteUnknown) }
        XCTAssertEqual(process.terminationStatus, 0)
        return url
        #else
        let name = variableRate ? "replay-caption-vfr" : "replay-caption-cfr"
        return try XCTUnwrap(Bundle(for: ReplayCaptionPlaybackTests.self).url(forResource: name, withExtension: "mp4"))
        #endif
    }
}

/// A real system group load delayed after completion; cancellation deliberately cannot retract that reply.
@MainActor private final class CaptionGroupGate {
    private var holdNext = false
    private var held: CheckedContinuation<Void, Never>?
    private(set) var releasedReplies = 0
    var isHolding: Bool { held != nil }
    func arm() { precondition(held == nil); holdNext = true }
    func release() { let continuation = held; held = nil; continuation?.resume() }
    func load(_ item: AVPlayerItem) async -> AVMediaSelectionGroup? {
        let group = try? await item.asset.loadMediaSelectionGroup(for: .legible)
        if holdNext {
            holdNext = false
            await withCheckedContinuation { held = $0 }
            releasedReplies += 1
        }
        return group
    }
}
