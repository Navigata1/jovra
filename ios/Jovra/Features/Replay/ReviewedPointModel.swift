import Foundation
import JovraCore
import Observation

/// Decisions are append-only. Display rows, pre-point calls and observed stats all use one fresh fold.
/// Replay reads its point rows, filters and scoreboard from `index`, rebuilt from that same fold after every edit.
@MainActor @Observable
final class ReviewedPointModel {
    private(set) var document: SessionDocument?
    private(set) var timeline: MatchTimeline?
    private(set) var index: ReplayPointIndex?
    /// What the last correction recalculated, from `ScoringEngine.diff` ("Score updated for points 42–124").
    private(set) var recalculation: String?
    private(set) var selectedID: String?
    private(set) var pointsWonA: DerivedStat?
    private(set) var firstServeInA: DerivedStat?
    private(set) var shots: DerivedStat?
    private(set) var isWorking = false
    var error: String?
    @ObservationIgnored private var library: LocalCaptureLibrary?
    @ObservationIgnored private var session: SessionID?
    @ObservationIgnored private var generation = UUID()

    var points: [TimelinePointRecord] { timeline?.points.filter { $0.kind == .point } ?? [] }
    var selected: TimelinePointRecord? { points.first { $0.id == selectedID } }
    var pointsWonAFraction: String {
        guard case .ratio(let value)? = pointsWonA?.value else { return "—" }
        return JovraFormat.count(value.n) + "/" + JovraFormat.count(value.d)
    }
    var scoreBefore: String {
        guard let point = selected, let call = point.call.value else { return "—" }
        switch call {
        case .points(let value): return value.server.rawValue + "–" + value.receiver.rawValue
        case .tiebreak(let value): return JovraFormat.count(value.server) + "–" + JovraFormat.count(value.receiver)
        case .deuce(let value): return value.kind == .deuce ? String(localized: "Deuce · 40–40", table: "Replay") : String(localized: "Deciding point · 40–40", table: "Replay")
        case .advantage(let value):
            guard let server = point.serverSide.value else { return "—" }
            return value.side.rawValue == server.rawValue ? "AD–40" : "40–AD"
        }
    }

    func select(_ id: String) { if points.contains(where: { $0.id == id }) { selectedID = id } }

    func open(library: LocalCaptureLibrary, session: SessionID) async {
        generation = UUID(); let token = generation
        self.library = library; self.session = session
        document = nil; timeline = nil; index = nil; selectedID = nil; recalculation = nil
        pointsWonA = nil; firstServeInA = nil; shots = nil
        error = nil; isWorking = true
        defer { if generation == token { isWorking = false } }
        do { try await refresh(library: library, session: session, selected: nil, token: token) }
        catch { if generation == token { self.error = String(localized: "Couldn't load the session's score. Reopen it to try again.", table: "Replay") } }
    }

    func append(winner: Side, startMs: Int, endMs: Int) async {
        await save { library, session in
            try await library.appendReviewedPoint(winner: winner, startMs: startMs, endMs: endMs, for: session)
        }
    }

    func correct(winner: Side) async {
        guard let point = selected else { return }
        await correct(pointID: point.id, winner: winner)
    }

    /// One-tap winner correction (user stories 162, 169, 184): appends a reviewed Supersede, refolds, and states what
    /// `ScoringEngine.diff` says changed.
    func correct(pointID: String, winner: Side) async {
        let previous = timeline
        await save { library, session in
            try await library.correctReviewedWinner(pointID: pointID, winner: winner, for: session)
        }
        guard error == nil, let previous, let current = timeline, let index else { return }
        recalculation = Self.recalculationText(ScoringEngine.diff(before: previous, after: current), index: index)
    }

    /// Adds a point that ends at the playhead and starts where the previous point ended (or at the video's start).
    func appendPoint(endingAt endMs: Int, winner: Side) async {
        let start = (index?.points.compactMap(\.endMs).filter { $0 < endMs }.max()).map { $0 + 1 } ?? 0
        await append(winner: winner, startMs: start, endMs: endMs)
    }

    func clearRecalculation() { recalculation = nil }

    static func recalculationText(_ changes: [ChangedValue], index: ReplayPointIndex) -> String {
        let numbers = changes.compactMap { change -> Int? in
            guard case .point(let id) = change else { return nil }
            return index.points.first { $0.id == id }?.number
        }
        guard let first = numbers.min(), let last = numbers.max() else {
            return String(localized: "Score and stats updated", table: "Replay")
        }
        if first == last {
            return String(localized: "Score updated for point \(JovraFormat.count(first))", table: "Replay")
        }
        return String(localized: "Score updated for points \(JovraFormat.count(first))–\(JovraFormat.count(last))", table: "Replay",
                      comment: "Recalculated toast after a correction, e.g. “Score updated for points 42–124”")
    }

    private func save(_ action: (LocalCaptureLibrary, SessionID) async throws -> SessionPointEvent) async {
        guard !isWorking, let library, let session else { return }
        let token = generation
        isWorking = true; error = nil
        defer { if generation == token { isWorking = false } }
        do {
            let point = try await action(library, session)
            try await refresh(library: library, session: session, selected: point.id, token: token)
        } catch {
            if generation == token {
                self.error = String(localized: "Couldn't confirm this point was saved. Check the time range and reopen the session before trying again.", table: "Replay")
            }
        }
    }

    private func refresh(library: LocalCaptureLibrary, session: SessionID, selected: String?, token: UUID) async throws {
        let loaded = try await library.load(session)
        guard loaded.match != nil else { return }
        let folded = try ScoringEngine.fold(ScoringInput(session: loaded))
        let won = try StatsEngine.stat(.pointsWon(.a), in: folded, sample: loaded.sample != nil)
        let serves = try StatsEngine.stat(.firstServeIn(.a), in: folded, sample: loaded.sample != nil)
        let shots = try StatsEngine.stat(.shots, in: folded, sample: loaded.sample != nil)
        guard generation == token else { return }
        document = loaded; timeline = folded; index = ReplayPointIndex(document: loaded, timeline: folded)
        pointsWonA = won; firstServeInA = serves; self.shots = shots
        selectedID = folded.points.first { $0.kind == .point && $0.id == selected }?.id
            ?? folded.points.first { $0.kind == .point }?.id
    }
}
