import CoreVideo
import Foundation
import Testing
import JovraCore
@testable import JovraVision

struct BaselineDetectorTests {
    // Synthetic trapezoid, width halves at the far end. Service rows calculated independently.
    private func scene(services: Bool = true, sidelines: Bool = true, offset: Int = 0) -> [UInt8] {
        var pixels = [UInt8](repeating: 50, count: 1280 * 720)
        func line(_ y: Int, _ half: Int) {
            for x in (640-half)...(640+half) { pixels[y * 1280 + x] = 235 }
        }
        line(660, 480)
        line(60, 240)
        if services {
            line(138 + offset, 204)
            line(435, 293)
        }
        if sidelines {
            for y in 60...660 {
                let half = 240 + Int((Double(y - 60) * 0.4).rounded())
                pixels[y * 1280 + 640 - half] = 235
                pixels[y * 1280 + 640 + half] = 235
            }
        }
        return pixels
    }

    @Test func fitsPerspectiveAndUsesIndependentServiceLines() throws {
        let fit = try BaselineDetector.detect(luma: scene(), width: 1280, height: 720)
        let centre = try #require(fit.project(CourtPoint(x: 0, y: 0)))
        #expect(abs(centre.x - 640) < 1)
        #expect(abs(centre.y - 260) < 1)
    }

    @Test func rejectsFourIsolatedHorizontalBars() {
        #expect(throws: BaselineDetector.Refusal.self) {
            try BaselineDetector.detect(luma: scene(sidelines: false), width: 1280, height: 720)
        }
    }

    @Test func refusesIncompleteOrInconsistentEvidence() {
        for input in [scene(services: false), scene(offset: 16), [], [UInt8](repeating: 230, count: 1280 * 720)] {
            #expect(throws: BaselineDetector.Refusal.self) {
                try BaselineDetector.detect(luma: input, width: 1280, height: 720)
            }
        }
    }
}


private struct StillReader: AnalysisWindowReader {
    let frame: AnalysisFrame?
    let info = AnalysisMediaInfo(segments: [.init(startMs: 0, durationMs: 1000)], fingerprint: "synthetic-court")
    func frames(in window: AnalysisWindow) -> AsyncThrowingStream<AnalysisFrame, any Error> {
        AsyncThrowingStream { continuation in
            if let frame { continuation.yield(frame) }
            continuation.finish()
        }
    }
    func audio(in window: AnalysisWindow) async throws -> AnalysisAudio? { nil }
}

extension BaselineDetectorTests {
    private func runStage(_ pixels: [UInt8]?, planar: Bool = false) async throws -> AnalysisWindowResult<CourtProposal> {
        var frame: AnalysisFrame?
        if let pixels {
            var buffer: CVPixelBuffer?
            let attrs = [kCVPixelBufferBytesPerRowAlignmentKey: 1024] as CFDictionary
            let format = planar ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange : kCVPixelFormatType_OneComponent8
            let code = CVPixelBufferCreate(nil, 1280, 720, format, attrs, &buffer)
            try #require(code == kCVReturnSuccess)
            let image = try #require(buffer)
            try #require(CVPixelBufferLockBaseAddress(image, []) == kCVReturnSuccess)
            defer { CVPixelBufferUnlockBaseAddress(image, []) }
            let address = planar ? CVPixelBufferGetBaseAddressOfPlane(image, 0) : CVPixelBufferGetBaseAddress(image)
            let base = try #require(address)
            let stride = planar ? CVPixelBufferGetBytesPerRowOfPlane(image, 0) : CVPixelBufferGetBytesPerRow(image)
            try #require(stride > 1280)
            try pixels.withUnsafeBytes { raw in
                let source = try #require(raw.baseAddress)
                for row in 0..<720 {
                    base.advanced(by: row * stride).copyMemory(from: source.advanced(by: row * 1280), byteCount: 1280)
                }
            }
            frame = AnalysisFrame(time: try MediaTime(value: 1, timescale: 30), pixelBuffer: image)
        }
        var state = AnalysisNoState()
        return try await CourtProposalStage().analyse(.init(index: 0, segment: 0, startMs: 0, endMs: 1000),
            media: StillReader(frame: frame), prior: AnalysisPriorOutputs([:]), state: &state)
    }

    @Test func readsPaddedFrameAndKeepsItsTimestamp() async throws {
        guard case .analysed(let proposals) = try await runStage(scene()) else {
            Issue.record("Expected one proposed court")
            return
        }
        try #require(proposals.count == 1)
        let expected = try MediaTime(value: 1, timescale: 30)
        #expect(proposals[0].time == expected)
        #expect(proposals[0].matrix.count == 9)
    }

    @Test func nativeBiPlanarFramesMatchTheMonochromeFixture() async throws {
        let native = try await runStage(scene(), planar: true)
        let fixture = try await runStage(scene())
        #expect(native == fixture)
    }

    @Test func missingAndRejectedFramesAreDistinct() async throws {
        #expect(try await runStage(nil) == .skipped(.noVideoFrames))
        #expect(try await runStage(scene(sidelines: false)) == .skipped(.belowCaptureGuidance))
    }
}

extension BaselineDetectorTests {
    @Test func decodedFixtureDoesNotProduceSpuriousLevelCourt() async throws {
        let reader = try await Fixture.reader(startMs: 4000)
        let stage = CourtProposalStage()
        var state = stage.initialState()
        let windows = AnalysisRunner.plan(stage.windowMs, over: reader.info.segments)
        #expect(windows.count == 12)
        for window in windows {
            let result = try await stage.analyse(window, media: reader, prior: AnalysisPriorOutputs([:]), state: &state)
            #expect(result == .skipped(.belowCaptureGuidance))
        }
    }
}
