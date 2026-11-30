import AVFoundation
import JovraCore
import JovraMedia
import XCTest
@testable import Jovra

/// Real synthetic video + embedded timed text, imported through the same service as Files.
final class ReplayCaptionPlaybackTests: XCTestCase {
    @MainActor
    func testVariableRateImportKeepsItsEmbeddedCaptionsAvailableAndSelectable() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = try await Self.video(at: folder.appendingPathComponent("vfr.mov"))
        let text = try await ReplaySubtitleFixture.write(to: folder.appendingPathComponent("text.mov"))
        let captioned = try await Self.mux(video: video, text: text, at: folder.appendingPathComponent("captioned.mov"))
        let hasTrack = await ReplayCaptions.hasCaptionTrack(captioned)
        XCTAssertTrue(hasTrack, "the input must really contain a legible track")
        let available = try await AVURLAsset(url: captioned).loadMediaSelectionGroup(for: .legible)
        XCTAssertFalse(try XCTUnwrap(available).options.isEmpty, "the fixture must provide actual selectable captions")
        let library = try LocalCaptureLibrary(root: folder.appendingPathComponent("library"))
        let id = try await library.importFile(captioned, playerName: "Synthetic player")
        let model = ReplayPlaybackModel(sampleMedia: nil)
        await model.open(library: library, session: id)
        defer { model.close() }
        XCTAssertEqual(model.state, .ready)
        XCTAssertNil(model.controller, "variable PTS must exercise the actual fallback, not CFR playback")
        let player = try XCTUnwrap(model.fallbackPlayer)
        XCTAssertTrue(model.hasCaptionTrack, "CC must remain available for the playable VFR original")
        let item = try XCTUnwrap(player.currentItem)
        let group = try await item.asset.loadMediaSelectionGroup(for: .legible)
        let captions = try XCTUnwrap(group)
        await ReplayCaptions.show(true, on: player)
        XCTAssertNotNil(item.currentMediaSelection.selectedMediaOption(in: captions))
        await ReplayCaptions.show(false, on: player)
        XCTAssertNil(item.currentMediaSelection.selectedMediaOption(in: captions))

        let plainID = try await library.importFile(video, playerName: "Synthetic player")
        await model.open(library: library, session: plainID)
        XCTAssertEqual(model.state, .ready)
        XCTAssertNotNil(model.fallbackPlayer)
        XCTAssertFalse(model.hasCaptionTrack, "an uncaptioned next video must not inherit CC availability")
    }

    @MainActor private static func video(at url: URL) async throws -> URL {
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
            let ticks = frame < 30 ? frame * 10 : 300 + (frame - 30) * 30
            XCTAssertTrue(adaptor.append(pixel, withPresentationTime: CMTime(value: Int64(ticks), timescale: 600)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return url
    }

    @MainActor private static func mux(video: URL, text: URL, at url: URL) async throws -> URL {
        let composition = AVMutableComposition()
        for (source, type) in [(video, AVMediaType.video), (text, .subtitle)] {
            let asset = AVURLAsset(url: source)
            let tracks = try await asset.loadTracks(withMediaType: type)
            let track = try XCTUnwrap(tracks.first)
            let range = try await track.load(.timeRange)
            let destination = try XCTUnwrap(composition.addMutableTrack(withMediaType: type,
                preferredTrackID: kCMPersistentTrackID_Invalid))
            try destination.insertTimeRange(range, of: track, at: .zero)
        }
        let exporter = try XCTUnwrap(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough))
        try await exporter.export(to: url, as: .mov)
        return url
    }
}

// tx3g subtitle (not a legacy nonselectable QuickTime text track).
private enum ReplaySubtitleFixture {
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
        let status = CMFormatDescriptionCreate(allocator: nil, mediaType: kCMMediaType_Subtitle, mediaSubType: kCMSubtitleFormatType_3GText,
                                               extensions: extensions as CFDictionary, formatDescriptionOut: &format)
        guard status == noErr, let format else { throw CocoaError(.fileWriteUnknown) }
        let input = AVAssetWriterInput(mediaType: .subtitle, outputSettings: nil, sourceFormatHint: format)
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
