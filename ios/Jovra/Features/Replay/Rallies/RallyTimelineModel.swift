import Foundation
import JovraCore
import JovraMedia
import JovraVision
import Observation
import os

/// Where the rally timeline may show. Hit detection is off in the capability registry until it passes its gate on
/// real courts (ADR-0031), so a normal launch shows nothing; `-rallyTimeline on` shows it for testing.
enum RallyTimelineAvailability {
    static func isOn(registry: CapabilityRegistry?, launch: LaunchConfiguration) -> Bool {
        if launch.rallyTimeline == .on { return true }
        return switch registry?.capability(id: HitDetector.capabilityID)?.status {
        case .estimated, .validated: true
        default: false
        }
    }
}

/// Finds one session's rallies from its sound, when the player asks, and keeps their verdicts.
@MainActor @Observable
final class RallyTimelineModel {
    enum State: Equatable {
        case loading
        /// Not listened to yet.
        case ready
        case listening(Double)
        /// Listened to: possibly with no rallies in it.
        case found(RallyTimeline)
        case noSound
        case failed
    }

    private(set) var state: State = .loading
    /// Why listening is waiting, while it waits.
    private(set) var hold: AnalysisPause?
    /// A verdict could not be saved.
    private(set) var saveFailed = false
    private(set) var selectedRallyID: Int?
    private(set) var selectedHitID: Int?

    @ObservationIgnored private var library: LocalCaptureLibrary?
    @ObservationIgnored private var session: SessionID?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var heard: Heard?
    @ObservationIgnored private let budget: any AnalysisBudget

    private static let log = Logger(subsystem: "com.islanddevcrew.jovra", category: "replay.rallies")
    private static let source = HitDetectionStage().source

    /// The hits in a recording and how long it is.
    private struct Heard {
        var hitsMs: [Int]
        var durationMs: Int
    }

    init(budget: any AnalysisBudget = DeviceAnalysisBudget()) { self.budget = budget }

    var timeline: RallyTimeline? { if case .found(let timeline) = state { timeline } else { nil } }
    var selectedRally: RallyTimeline.Rally? {
        timeline?.rallies.first { $0.id == selectedRallyID } ?? timeline?.rallies.first
    }
    var selectedHit: RallyTimeline.Hit? { selectedRally?.hits.first { $0.id == selectedHitID } }

    func open(library: LocalCaptureLibrary, session: SessionID) async {
        close()
        let token = generation
        self.library = library; self.session = session
        let saved = await Self.savedOutput(library: library, session: session)
        guard token == generation else { return }
        if let saved { await show(saved, token: token) } else { state = .ready }
    }

    func close() {
        generation = UUID()
        work?.cancel(); work = nil
        state = .loading; hold = nil; saveFailed = false
        selectedRallyID = nil; selectedHitID = nil; heard = nil
    }

    // MARK: Listening

    func listen() {
        guard let library, let session, work == nil else { return }
        let token = generation
        state = .listening(0)
        work = Task {
            defer { if token == generation { hold = nil } }
            do {
                let analyzer = VisionAnalyzer(capabilityID: HitDetector.capabilityID, library: library, stages: { [HitDetectionStage()] },
                                              budget: budget) { [weak self] pause in await self?.wait(for: pause, token: token) }
                // Always a first attempt, so it goes on from the last saved window, also after a failure. A second attempt
                // empties the analysis folder, which holds every other stage's work too.
                try await analyzer.analyze(session, attempt: 1, from: 0) { [weak self] progress in
                    await self?.advance(to: progress, token: token)
                }
                let output = await Self.savedOutput(library: library, session: session)
                guard token == generation else { return }
                work = nil
                if let output { await show(output, token: token) } else { state = .failed }
            } catch is CancellationError {
                if token == generation { work = nil; state = .ready }
            } catch {
                Self.log.error("listening failed: \(error.localizedDescription, privacy: .private)")
                if token == generation { work = nil; state = .failed }
            }
        }
    }

    func stopListening() { work?.cancel() }

    private func advance(to progress: Double, token: UUID) {
        if token == generation, case .listening = state { state = .listening(progress); hold = nil }
    }

    private func wait(for pause: AnalysisPause, token: UUID) {
        if token == generation, case .listening = state { hold = pause }
    }

    /// The finished result for this recording and this method version, or nil when there is none to trust.
    private static func savedOutput(library: LocalCaptureLibrary, session: SessionID) async -> AnalysisStageOutput<SoundOnset>? {
        let file = await library.analysisFolder(session).appendingPathComponent("\(HitDetectionStage.id.rawValue).output.json")
        guard let sources = try? await library.analysisSources(session) else { return nil }
        return await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: file),
                  let output = try? JSONDecoder().decode(AnalysisStageOutput<SoundOnset>.self, from: data),
                  output.version == HitDetector.version,
                  output.media.segments == sources.map({ AnalysisSegment(startMs: $0.startMs, durationMs: $0.durationMs) })
            else { return nil }
            return output
        }.value
    }

    private func show(_ output: AnalysisStageOutput<SoundOnset>, token: UUID) async {
        guard !output.coverage.analysed.isEmpty else { state = .noSound; return }
        let onsets = output.observations
        let hits = await Task.detached(priority: .userInitiated) {
            HitDetector.hits(among: onsets).map { Int((Double($0.timeUs) / 1_000).rounded()) }
        }.value
        guard token == generation else { return }
        heard = Heard(hitsMs: hits, durationMs: output.media.segments.map { $0.startMs + $0.durationMs }.max() ?? 0)
        await rebuild(token: token)
    }

    /// Every number shown comes from the hits and the verdicts as they are stored now.
    private func rebuild(token: UUID) async {
        guard let heard, let reviews = await reviewStore(), token == generation else { return }
        do {
            let verdicts = HitReviewStore.verdicts(try reviews.decisions(), for: heard.hitsMs)
            state = .found(try RallyTimeline(hitTimesMs: heard.hitsMs, durationMs: heard.durationMs, verdicts: verdicts))
        } catch {
            Self.log.error("rallies could not be built: \(error.localizedDescription, privacy: .private)")
            state = .failed
        }
    }

    private func reviewStore() async -> HitReviewStore? {
        guard let library, let session else { return nil }
        return HitReviewStore(file: await library.hitReviewFile(session))
    }

    // MARK: Choosing

    /// The playhead moved: follow it into another rally, and to the hit it has just reached.
    func follow(_ playheadMs: Int) {
        guard let rally = timeline?.rally(at: playheadMs) else { return }
        if rally.id != selectedRallyID { selectedRallyID = rally.id }
        let reached = rally.hits.last { $0.tMs <= playheadMs + Self.reachMs }?.id
        if reached != selectedHitID { selectedHitID = reached }
    }

    /// A seek lands on a frame, which can start up to a frame before the hit.
    private static let reachMs = 60

    func select(_ rally: RallyTimeline.Rally) {
        selectedRallyID = rally.id
        selectedHitID = rally.hits.first?.id
    }

    func select(_ hit: RallyTimeline.Hit) { selectedHitID = hit.id }

    /// The rally `offset` places away, or nil past either end.
    func rally(offset: Int) -> RallyTimeline.Rally? {
        guard let timeline, let current = selectedRally, let index = timeline.rallies.firstIndex(where: { $0.id == current.id }),
              timeline.rallies.indices.contains(index + offset) else { return nil }
        return timeline.rallies[index + offset]
    }

    // MARK: Verdicts

    func decide(_ verdict: HitVerdict?, for hits: [RallyTimeline.Hit]) async {
        guard let reviews = await reviewStore() else { return }
        let token = generation, now = Date()
        do {
            try reviews.append(hits.map { .init(hitMs: $0.tMs, verdict: verdict, source: Self.source, at: now) })
            saveFailed = false
            await rebuild(token: token)
        } catch {
            Self.log.error("verdict not saved: \(error.localizedDescription, privacy: .private)")
            saveFailed = true
        }
    }

    /// Everything in the rally the player did not reject is a hit.
    func confirm(_ rally: RallyTimeline.Rally) async {
        await decide(.confirmed, for: rally.hits.filter { $0.verdict == nil })
    }
}
