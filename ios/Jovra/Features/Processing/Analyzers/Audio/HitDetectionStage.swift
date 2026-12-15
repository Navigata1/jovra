import Foundation
import JovraCore
import JovraMedia
import JovraVision

/// Audio hit detection as an analysis stage: the sudden sounds in each window of the recording. Which of them are
/// hits is decided over the whole recording afterwards (`HitDetector.hits`), so the saved output is what was heard.
struct HitDetectionStage: AnalysisStage {
    static let id: AnalysisStageID = "audio.hitDetection"
    var id: AnalysisStageID { Self.id }
    var version: String { HitDetector.version }
    var inputs: [AnalysisStageID] { [] }
    var windowMs: Int { HitDetector.windowMs }

    func analyse(_ window: AnalysisWindow, media: any AnalysisWindowReader, prior: AnalysisPriorOutputs,
                 state: inout AnalysisNoState) async throws -> AnalysisWindowResult<SoundOnset> {
        let segment = media.info.segments[window.segment]
        let range = HitDetector.rangeToRead(startMs: window.startMs, endMs: window.endMs, segmentStartMs: segment.startMs,
                                            segmentEndMs: segment.startMs + segment.durationMs)
        let read = AnalysisWindow(index: window.index, segment: window.segment, startMs: range.lowerBound, endMs: range.upperBound)
        guard let audio = try await media.audio(in: read) else { return .skipped(.noAudio) }
        return .analysed(HitDetector.onsets(startMs: window.startMs, endMs: window.endMs, samples: audio.samples,
                                            rate: audio.sampleRate, samplesStartMs: range.lowerBound))
    }
}
