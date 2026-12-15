import AVFoundation
import JovraCore
import Observation
import SwiftUI

/// Loads the session the processing screen shows and its poster frame, and makes sure a saved session
/// has a processing job. Stage state itself comes from `ProcessingScheduler`.
@MainActor @Observable
final class ProcessingScreenModel {
    enum Phase {
        case loading
        case missing
        case unavailable
        case ready(SessionDocument)
    }

    private(set) var phase = Phase.loading
    private(set) var thumbnail: CGImage?

    func open(_ session: SessionID, library availability: LocalCaptureAvailability) async {
        guard case .ready(let library) = availability else { phase = .unavailable; return }
        let document: SessionDocument
        do { document = try await library.load(session) } catch { phase = .missing; return }
        phase = .ready(document)
        let scheduler = ProcessingScheduler.shared
        await scheduler.activate()
        if scheduler.job(session) == nil, ProcessingStagePresentation.isViewable(document.original) {
            await scheduler.enqueue(session)
        }
        thumbnail = await Self.posterFrame(document, session: session, library: library)
    }

    static func posterFrame(_ document: SessionDocument, session: SessionID, library: LocalCaptureLibrary) async -> CGImage? {
        let segments = document.recording.segments.filter(\.finalized)
        guard let segment = segments.min(by: { $0.index < $1.index }) else { return nil }
        let saved = document.recording.mode == .import ? segment.rotationDegrees : nil
        let time = CMTime(seconds: min(0.5, Double(segment.durationMs) / 2000), preferredTimescale: 600)
        return try? await library.poster(session, relativePath: segment.file.path, savedRotation: saved,
                                         time: time, maximumSize: CGSize(width: 640, height: 640))
    }
}
