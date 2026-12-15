import Foundation
import JovraCore

/// What the player said about one hit. Nothing said yet is no verdict at all.
enum HitVerdict: String, Codable, Equatable, Sendable {
    case confirmed
    /// Not a hit: a bounce, a step, another court.
    case rejected
}

/// The rallies in one recording, as heard: every hit with what the player said about it. A rejected hit stays in
/// its rally, so it can be put back, but no number counts it.
struct RallyTimeline: Equatable, Sendable {
    struct Hit: Identifiable, Equatable, Sendable {
        /// The time it was heard, in session milliseconds. Two hits are never this close, so it names the hit.
        var tMs: Int
        var verdict: HitVerdict?
        var id: Int { tMs }
    }

    struct Rally: Identifiable, Equatable, Sendable {
        var hits: [Hit]
        /// The first sound heard, rejected or not, so a rally keeps its name while it is being reviewed.
        var id: Int { hits.first?.tMs ?? 0 }
        var startMs: Int { hits.first?.tMs ?? 0 }
        var endMs: Int { hits.last?.tMs ?? 0 }
        var counted: [Hit] { hits.filter { $0.verdict != .rejected } }
        /// From the first counted hit to the last. Nil for fewer than two: one sound has no length.
        var lengthMs: Int? {
            guard let first = counted.first, let last = counted.last, last.tMs > first.tMs else { return nil }
            return last.tMs - first.tMs
        }
        /// The mean time from one counted hit to the next.
        var betweenHitsMs: Int? {
            lengthMs.map { Int((Double($0) / Double(counted.count - 1)).rounded()) }
        }
        var isReviewed: Bool { hits.allSatisfy { $0.verdict != nil } }
        /// An estimate until the player has decided on every hit (ADR-0004).
        var provenance: Provenance { isReviewed ? .reviewed : .estimated }
    }

    var rallies: [Rally]
    /// How long the recording is, for placing rallies on it.
    var durationMs: Int

    var hitCount: Int { rallies.reduce(0) { $0 + $1.counted.count } }

    /// Groups hit times into rallies (`RallySegmenter`: a gap of three seconds ends one) and adds the verdicts.
    init(hitTimesMs: [Int], durationMs: Int, verdicts: [Int: HitVerdict] = [:]) throws {
        let times = Set(hitTimesMs).sorted()
        self.durationMs = max(durationMs, times.last ?? 0)
        let candidates = times.map { HitCandidate(id: "hit-\($0)", tMs: $0) }
        let points = try RallySegmenter.segment(hits: candidates, bookmarks: [],
                                                parameters: RallySegmentParameters(durationMs: self.durationMs)).candidates
        rallies = points.flatMap(\.rallies).map { span in
            Rally(hits: times.filter { $0 >= span.startMs && $0 <= span.endMs }.map { Hit(tMs: $0, verdict: verdicts[$0]) })
        }
    }

    /// The rally on screen at `ms`: the one being played, or whose end was just passed.
    func rally(at ms: Int, after tailMs: Int = 1_500) -> Rally? {
        rallies.last { ms >= $0.startMs && ms <= $0.endMs + tailMs }
    }

    func nearestRally(to ms: Int) -> Rally? {
        rallies.min { distance($0, ms) < distance($1, ms) }
    }

    private func distance(_ rally: Rally, _ ms: Int) -> Int { max(rally.startMs - ms, ms - rally.endMs, 0) }
}
