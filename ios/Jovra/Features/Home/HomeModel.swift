import CoreGraphics
import Foundation
import JovraCore
import Observation

/// Loads Home's session documents, computes the dashboard and the latest session's poster frame.
@MainActor @Observable
final class HomeModel {
    enum Phase: Equatable {
        case loading
        case loaded(HomeDashboard)
        /// The local library could not be opened.
        case unavailable
        /// The sessions could not be read.
        case failed
    }

    /// Reads the session documents Home counts.
    typealias Source = @Sendable (LocalCaptureAvailability, LaunchConfiguration) async throws -> [SessionDocument]
    /// Folds them into the dashboard (every match replayed through the scoring and stats engines).
    typealias Builder = @Sendable ([SessionDocument], Date) -> HomeDashboard

    private(set) var phase = Phase.loading
    private(set) var thumbnail: CGImage?
    private var thumbnailFor: String?
    /// Loads started so far; a load publishes only while it is the newest.
    @ObservationIgnored private var loads = 0
    @ObservationIgnored private let source: Source
    @ObservationIgnored private let build: Builder

    init(source: @escaping Source = { try await HomeSessionSource.documents(library: $0, launch: $1) },
         build: @escaping Builder = { HomeDashboard.make(sessions: $0, now: $1) }) {
        self.source = source
        self.build = build
    }

    /// The clock the greeting and captions read (fixed by a UI-test launch in DEBUG builds).
    var now: Date {
        #if DEBUG
        if let fixed = HomeScenario.now { return fixed }
        #endif
        return Date()
    }

    /// Reads the sessions, folds them off the main actor (as MatchOverview does) and publishes the result. Loads
    /// overlap (first appearance, returning to the tab, pull to refresh); only the newest one publishes, so an older
    /// fold that finishes later never replaces a newer result.
    func load(library: LocalCaptureAvailability, launch: LaunchConfiguration) async {
        loads += 1
        let generation = loads
        let documents: [SessionDocument]
        do {
            documents = try await source(library, launch)
        } catch HomeSessionSource.LoadError.libraryUnavailable {
            publish(.unavailable, generation); return
        } catch {
            publish(.failed, generation); return
        }
        let build = build, now = now
        let work = Task.detached(priority: .userInitiated) { build(documents, now) }
        let dashboard = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        guard !Task.isCancelled, publish(.loaded(dashboard), generation),
              case .populated(let overview) = dashboard.content, thumbnailFor != overview.latest.id,
              let latest = documents.first(where: { $0.id == overview.latest.id }) else { return }
        let frame = await HomeSessionSource.posterFrame(for: latest, library: library)
        guard generation == loads else { return }
        thumbnailFor = overview.latest.id
        thumbnail = frame
    }

    /// Publishes `phase` when it comes from the newest load; returns whether it did.
    @discardableResult
    private func publish(_ phase: Phase, _ generation: Int) -> Bool {
        guard generation == loads else { return false }
        self.phase = phase
        return true
    }
}
