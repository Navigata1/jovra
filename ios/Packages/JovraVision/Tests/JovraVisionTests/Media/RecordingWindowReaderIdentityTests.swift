import AVFoundation
import Foundation
import JovraVision
import Testing

@Suite(.serialized) struct RecordingWindowReaderIdentityTests {
    @Test(arguments: [false, true])
    func equalSizedDifferentFootageInvalidatesEarlierAnalysis(interrupted: Bool) async throws {
        let folder = Workspace.make()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clips = try await makeClips(in: folder)
        let red = try await open(clips.red)
        let blue = try await open(clips.blue)
        #expect(red.info.fingerprint != blue.info.fingerprint)
        let stages: [any AnalysisStage] = [FixtureLumaStage()]
        let shared = folder.appendingPathComponent("shared")
        if interrupted {
            let dying = KillingReader(base: red, killOnRequest: 2)
            await #expect(throws: SimulatedKill.self) {
                try await AnalysisRunner(stages: stages, reader: dying, workspace: shared).run()
            }
        } else {
            _ = try await AnalysisRunner(stages: stages, reader: red, workspace: shared).run()
        }
        let reused = try await AnalysisRunner(stages: stages, reader: blue, workspace: shared).run()
        let fresh = try await AnalysisRunner(stages: stages, reader: open(clips.blue),
                                              workspace: folder.appendingPathComponent("fresh")).run()
        let actual = try JSONDecoder().decode(AnalysisStageOutput<FrameLuma>.self,
                                              from: #require(reused.outputs[FixtureLumaStage.id]))
        let expected = try JSONDecoder().decode(AnalysisStageOutput<FrameLuma>.self,
                                                from: #require(fresh.outputs[FixtureLumaStage.id]))
        #expect(actual.observations.count == 30)
        #expect(actual.observations == expected.observations)
        #expect(reused.resumes.isEmpty)
    }

    @Test func anIdenticalFileCopyHasTheSameIdentity() async throws {
        let folder = Workspace.make()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clips = try await makeClips(in: folder)
        let copy = folder.appendingPathComponent("copy.mp4")
        try FileManager.default.copyItem(at: clips.red, to: copy)
        let original = try await open(clips.red)
        let copied = try await open(copy)
        #expect(original.info == copied.info)
    }

    @Test func openingInACancelledTaskPropagatesCancellation() async throws {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await RecordingWindowReader.open([])
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    private func open(_ url: URL) async throws -> RecordingWindowReader {
        try await RecordingWindowReader.open([.init(url: url, startMs: 0, durationMs: 1000)])
    }

    /// Small, silent, constant-color clips with different decoded pictures and equal byte counts.
    private func makeClips(in folder: URL) async throws -> (red: URL, blue: URL) {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let red = folder.appendingPathComponent("red.mp4")
        let blue = folder.appendingPathComponent("blue.mp4")
        try await writeClip(red, pixel: 0xffff0000)
        try await writeClip(blue, pixel: 0xff0000ff)
        var data = try [red, blue].map { try Data(contentsOf: $0) }
        let targetSize = data.map(\.count).max()! + 64
        for index in data.indices {
            let padding = targetSize - data[index].count
            var size = UInt32(padding).bigEndian
            data[index].append(Data(bytes: &size, count: 4))
            data[index].append(Data("free".utf8))
            data[index].append(Data(repeating: 0, count: padding - 8))
            try data[index].write(to: [red, blue][index])
        }
        #expect(data[0].count == data[1].count && data[0] != data[1])
        let redReader = try await open(red)
        let blueReader = try await open(blue)
        let window = AnalysisWindow(index: 0, segment: 0, startMs: 0, endMs: 1000)
        var redLuma: [Int] = [], blueLuma: [Int] = []
        for try await frame in redReader.frames(in: window) { redLuma.append(frame.meanLuma()) }
        for try await frame in blueReader.frames(in: window) { blueLuma.append(frame.meanLuma()) }
        #expect(redLuma.count == 30 && blueLuma.count == 30)
        #expect(Set(redLuma).count == 1 && Set(blueLuma).count == 1)
        #expect(try #require(redLuma.first) > #require(blueLuma.first))
        return (red, blue)
    }

    private func writeClip(_ url: URL, pixel: UInt32) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64,
        ])
        writer.add(input)
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let pool = try #require(adaptor.pixelBufferPool)
        var buffer: CVPixelBuffer?
        try #require(CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess)
        let pixels = try #require(buffer)
        CVPixelBufferLockBaseAddress(pixels, [])
        let base = try #require(CVPixelBufferGetBaseAddress(pixels))
        let count = CVPixelBufferGetBytesPerRow(pixels) * 64 / MemoryLayout<UInt32>.size
        base.assumingMemoryBound(to: UInt32.self).initialize(repeating: pixel, count: count)
        CVPixelBufferUnlockBaseAddress(pixels, [])
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        for index in 0..<30 {
            while !input.isReadyForMoreMediaData {
                try #require(ContinuousClock.now < deadline)
                try await Task.sleep(for: .milliseconds(1))
            }
            try #require(adaptor.append(pixels, withPresentationTime: CMTime(value: Int64(index), timescale: 30)))
        }
        writer.endSession(atSourceTime: CMTime(value: 1, timescale: 1))
        input.markAsFinished()
        await writer.finishWriting()
        try #require(writer.status == .completed)
    }
}
