import Foundation
import JovraCore

/// Where rally-only playback's cuts come from (N7's source badge).
enum RallyOnlySource: Equatable, Sendable {
    /// The player's own points and marks (Manual).
    case marks
    /// Rallies found by sound (T34). Estimated until reviewed, and only where `audio.hitDetection` is switched on;
    /// it stays disabled in the registry (ADR-0031), so a Release build never cuts from it.
    case rallyFinding
}

/// One row of the clip list: a point, or a mark that no point covers, with its rolls applied.
struct RallyOnlyClip: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// The point's number in the match.
        case point(Int)
        case mark
    }

    /// The clip's target: the point's first event id (it survives corrections) or the mark's id.
    let id: String
    let kind: Kind
    let startMs: Int
    let endMs: Int
    /// The clip's length with its pre-roll and post-roll, inside the recording.
    let lengthMs: Int
    let isIncluded: Bool
    /// The rolls this clip plays with: its own where it has them, otherwise the session's.
    let preRollMs: Int
    let postRollMs: Int
    /// The clip has a pre-roll or post-roll of its own (story 195) rather than only the session's.
    let hasOwnRolls: Bool

    init(id: String, kind: Kind, startMs: Int, endMs: Int, lengthMs: Int, isIncluded: Bool,
         preRollMs: Int = RallyRolls.defaultPreRollMs, postRollMs: Int = RallyRolls.defaultPostRollMs,
         hasOwnRolls: Bool = false) {
        self.id = id
        self.kind = kind
        self.startMs = startMs
        self.endMs = endMs
        self.lengthMs = lengthMs
        self.isIncluded = isIncluded
        self.preRollMs = preRollMs
        self.postRollMs = postRollMs
        self.hasOwnRolls = hasOwnRolls
    }
}

/// Rally-only playback for one session (N7, user stories 192–195), computed from the session document alone: no
/// automatic analysis. Nil when the session has no point or mark with a time to cut around.
struct RallyOnlySummary: Equatable, Sendable {
    let plan: RallyOnlyPlan
    let clips: [RallyOnlyClip]
    let source: RallyOnlySource
    let preRollMs: Int
    let postRollMs: Int

    init?(document: SessionDocument) {
        let durationMs = document.recording.durationMs
            ?? document.recording.segments.map { $0.startMs + $0.durationMs }.max() ?? 0
        guard durationMs > 0 else { return nil }
        let rolls = document.rallyPlayback
        let pre = rolls?.preRollMs ?? RallyRolls.defaultPreRollMs
        let post = rolls?.postRollMs ?? RallyRolls.defaultPostRollMs
        let overrides = Dictionary((rolls?.clips ?? []).map { ($0.targetId, $0) }, uniquingKeysWith: { first, _ in first })
        let inRecording = { (ms: Int) in ms >= 0 && ms <= durationMs }

        var candidates: [(target: RallyTarget, kind: RallyOnlyClip.Kind)] = []
        if let timeline = try? ScoringEngine.fold(ScoringInput(session: document)) {
            for point in ReplayPointIndex(document: document, timeline: timeline).points {
                guard let start = point.startMs, let end = point.endMs, end >= start, inRecording(start), inRecording(end) else { continue }
                candidates.append((RallyTarget(targetId: point.originID, startMs: start, endMs: end), .point(point.number)))
            }
        }
        let spans = candidates.map { ($0.target.startMs, $0.target.endMs) }
        for mark in document.marks ?? [] where inRecording(mark.tMs) && !spans.contains(where: { $0.0 <= mark.tMs && mark.tMs <= $0.1 }) {
            candidates.append((RallyTarget(targetId: mark.id, startMs: mark.tMs, endMs: mark.tMs), .mark))
        }
        guard !candidates.isEmpty,
              let plan = try? RallyOnlyPlan.build(targets: candidates.map(\.target), rolls: rolls, durationMs: durationMs) else { return nil }

        self.plan = plan
        self.source = .marks
        self.preRollMs = pre
        self.postRollMs = post
        clips = candidates
            .sorted { ($0.target.startMs, $0.target.endMs, $0.target.targetId) < ($1.target.startMs, $1.target.endMs, $1.target.targetId) }
            .map { candidate in
                let target = candidate.target
                let override = overrides[target.targetId]
                let clipPre = override?.preRollMs ?? pre
                let clipPost = override?.postRollMs ?? post
                let from = max(0, target.startMs - clipPre)
                let to = min(durationMs, target.endMs + clipPost)
                return RallyOnlyClip(id: target.targetId, kind: candidate.kind, startMs: target.startMs, endMs: target.endMs,
                                     lengthMs: max(0, to - from), isIncluded: override?.excluded != true,
                                     preRollMs: clipPre, postRollMs: clipPost,
                                     hasOwnRolls: override?.preRollMs != nil || override?.postRollMs != nil)
            }
    }

    /// Something to play: at least one clip is ticked.
    var canPlay: Bool { !plan.ranges.isEmpty }
}

/// Rally-only copy (screens.md N7). Times are truncated to whole seconds or minutes, so kept time is never overstated.
enum RallyOnlyText {
    /// Ten minutes and longer read in minutes ("22 min of 54"); shorter sessions in m:ss ("1:12 of 3:00").
    private static let minutesFrom = 600_000

    static var unavailable: String { String(localized: "Mark points to watch rallies only", table: "Replay.RallyOnly") }

    /// The plain player Replay uses for a video whose frame rate changes as it plays cannot play a cut.
    static var unsteadyVideo: String {
        String(localized: "Rally only needs a video with a steady frame rate. This one changes as it plays.",
               table: "Replay.RallyOnly")
    }

    /// "Rally only · 22 min of 54".
    static func caption(_ plan: RallyOnlyPlan) -> String {
        if plan.durationMs >= minutesFrom {
            let kept = minutes(plan.keptMs, width: .abbreviated)
            let total = JovraFormat.count(plan.durationMs / 60_000)
            return String(localized: "Rally only · \(kept) of \(total)", table: "Replay.RallyOnly",
                          comment: "Rally-only caption: time kept of the session's length in minutes, e.g. Rally only · 22 min of 54")
        }
        let kept = JovraFormat.clock(seconds: Double(plan.keptMs) / 1_000)
        let total = JovraFormat.clock(seconds: Double(plan.durationMs) / 1_000)
        return String(localized: "Rally only · \(kept) of \(total)", table: "Replay.RallyOnly",
                      comment: "Rally-only caption: time kept of the session's length in minutes, e.g. Rally only · 22 min of 54")
    }

    /// The toggle's spoken length: "22 minutes of 54".
    static func spokenLength(_ plan: RallyOnlyPlan) -> String {
        if plan.durationMs >= minutesFrom {
            let kept = minutes(plan.keptMs, width: .wide)
            let total = JovraFormat.count(plan.durationMs / 60_000)
            return String(localized: "\(kept) of \(total)", table: "Replay.RallyOnly",
                          comment: "VoiceOver: rally-only time kept of the session's length, e.g. 22 minutes of 54")
        }
        return String(localized: "\(spoken(plan.keptMs)) of \(spoken(plan.durationMs))", table: "Replay.RallyOnly",
                      comment: "VoiceOver: rally-only time kept of the session's length, e.g. 22 minutes of 54")
    }

    static func source(_ source: RallyOnlySource) -> String {
        switch source {
        case .marks: String(localized: "From your marks", table: "Replay.RallyOnly")
        case .rallyFinding: String(localized: "From rally finding · Needs review", table: "Replay.RallyOnly")
        }
    }

    /// The chip over skipped time: "+0:42", and "Showing 0:42" while that stretch plays.
    static func chip(_ gap: RallyOnlyPlan.Gap, showing: Bool) -> String {
        guard showing else { return gap.label }
        let length = String(gap.label.drop { $0 == "+" })
        return String(localized: "Showing \(length)", table: "Replay.RallyOnly",
                      comment: "A skipped stretch that is playing now, e.g. Showing 0:42")
    }

    /// "Skipped 42 seconds, show" / "Showing 42 seconds".
    static func spokenChip(_ gap: RallyOnlyPlan.Gap, showing: Bool) -> String {
        let length = spoken(gap.durationMs)
        return showing
            ? String(localized: "Showing \(length)", table: "Replay.RallyOnly", comment: "VoiceOver: a skipped stretch playing now")
            : String(localized: "Skipped \(length), show", table: "Replay.RallyOnly",
                     comment: "VoiceOver: a skipped stretch on the timeline; activating it plays that stretch once")
    }

    static func title(_ clip: RallyOnlyClip) -> String {
        switch clip.kind {
        case .point(let number):
            String(localized: "Point \(JovraFormat.count(number))", table: "Replay.RallyOnly", comment: "A clip cut around a point")
        case .mark: String(localized: "Mark", table: "Replay.RallyOnly", comment: "A clip cut around a mark no point covers")
        }
    }

    /// "18:23 · 26.3s": where the clip's point or mark is, and how long the clip plays; "· Own timing" when the clip
    /// has a pre-roll or post-roll of its own.
    static func detail(_ clip: RallyOnlyClip) -> String {
        let at = JovraFormat.clock(seconds: Double(clip.startMs) / 1_000)
        let length = JovraFormat.seconds(ms: clip.lengthMs)
        guard clip.hasOwnRolls else {
            return String(localized: "\(at) · \(length)", table: "Replay.RallyOnly",
                          comment: "A clip's time in the session and its length with pre-roll and post-roll, e.g. 18:23 · 26.3s")
        }
        return String(localized: "\(at) · \(length) · Own timing", table: "Replay.RallyOnly",
                      comment: "A clip with its own pre-roll or post-roll: its time, its length and a note, e.g. 18:23 · 26.3s · Own timing")
    }

    /// One clip's own pre-roll or post-roll row: "Before point 42", "After this mark".
    static func clipRollTitle(_ clip: RallyOnlyClip, after: Bool) -> String {
        switch (clip.kind, after) {
        case (.point(let number), false):
            String(localized: "Before point \(JovraFormat.count(number))", table: "Replay.RallyOnly",
                   comment: "One clip's pre-roll: video kept before that point, e.g. Before point 42")
        case (.point(let number), true):
            String(localized: "After point \(JovraFormat.count(number))", table: "Replay.RallyOnly",
                   comment: "One clip's post-roll: video kept after that point, e.g. After point 42")
        case (.mark, false):
            String(localized: "Before this mark", table: "Replay.RallyOnly", comment: "One clip's pre-roll, around a mark")
        case (.mark, true):
            String(localized: "After this mark", table: "Replay.RallyOnly", comment: "One clip's post-roll, around a mark")
        }
    }

    /// The button that opens one clip's own timing: "Timing for point 42".
    static func clipTiming(_ clip: RallyOnlyClip) -> String {
        switch clip.kind {
        case .point(let number):
            String(localized: "Timing for point \(JovraFormat.count(number))", table: "Replay.RallyOnly",
                   comment: "Button: show one clip's own pre-roll and post-roll, e.g. Timing for point 42")
        case .mark:
            String(localized: "Timing for this mark", table: "Replay.RallyOnly",
                   comment: "Button: show the pre-roll and post-roll of a clip cut around a mark")
        }
    }

    /// A pre-roll or post-roll: "1.5s".
    static func roll(_ ms: Int) -> String { JovraFormat.seconds(ms: ms) }

    private static func minutes(_ ms: Int, width: Duration.UnitsFormatStyle.UnitWidth) -> String {
        Duration.seconds(max(0, ms) / 60_000 * 60)
            .formatted(Duration.UnitsFormatStyle(allowedUnits: [.minutes], width: width).locale(.autoupdatingCurrent))
    }

    /// "42 seconds", "1 minute, 5 seconds", "3 minutes".
    private static func spoken(_ ms: Int) -> String {
        Duration.seconds(max(0, ms) / 1_000)
            .formatted(Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes, .seconds], width: .wide)
                .locale(.autoupdatingCurrent))
    }
}
