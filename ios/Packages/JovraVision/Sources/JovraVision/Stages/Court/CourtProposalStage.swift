import CoreVideo
import JovraCore

/// Native image coordinates. A proposal is valid for its sampled frame only, never a saved calibration.
struct CourtProposal: Codable, Equatable, Sendable {
    let time: MediaTime
    let width: Int
    let height: Int
    let matrix: [Double]
}

/// Internal only. Sample the first decoded frame per second of level, upright footage.
/// No capability registration or session mutation until the held-out evaluation passes.
struct CourtProposalStage: AnalysisStage {
    let id: AnalysisStageID = "experimental.court"
    let version = "0.1.0"
    let inputs: [AnalysisStageID] = []
    let windowMs = 1000

    func analyse(_ window: AnalysisWindow, media: any AnalysisWindowReader, prior: AnalysisPriorOutputs,
                 state: inout AnalysisNoState) async throws -> AnalysisWindowResult<CourtProposal> {
        try Task.checkCancellation()
        for try await frame in media.frames(in: window) {
            try Task.checkCancellation()
            guard let luma = packedLuma(frame) else { return .skipped(.belowCaptureGuidance) }
            do {
                let fit = try BaselineDetector.detect(luma: luma, width: frame.width, height: frame.height)
                try Task.checkCancellation()
                return .analysed([CourtProposal(time: frame.time, width: frame.width,
                                                height: frame.height, matrix: fit.matrix)])
            } catch is BaselineDetector.Refusal {
                try Task.checkCancellation()
                return .skipped(.belowCaptureGuidance)
            }
        }
        try Task.checkCancellation()
        return .skipped(.noVideoFrames)
    }

    private func packedLuma(_ frame: AnalysisFrame) -> [UInt8]? {
        let buffer = frame.pixelBuffer
        let format = CVPixelBufferGetPixelFormatType(buffer)
        let planar = format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        guard planar || format == kCVPixelFormatType_OneComponent8,
              (320...8192).contains(frame.width), (180...8192).contains(frame.height),
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let stride = planar ? CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) : CVPixelBufferGetBytesPerRow(buffer)
        guard stride >= frame.width,
              let base = planar ? CVPixelBufferGetBaseAddressOfPlane(buffer, 0) : CVPixelBufferGetBaseAddress(buffer)
        else { return nil }
        var pixels = [UInt8]()
        pixels.reserveCapacity(frame.width * frame.height)
        for y in 0..<frame.height {
            let row = base.advanced(by: y * stride).assumingMemoryBound(to: UInt8.self)
            pixels.append(contentsOf: UnsafeBufferPointer(start: row, count: frame.width))
        }
        return pixels
    }
}
