import Foundation

/// One mark a later ticket adds to the event timeline: a gap chip ("+0:42", N7) or a highlighted range (an export
/// range, T36). Times are session milliseconds.
struct ReplayTimelineDecorationItem: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// A short labelled chip at `startMs`.
        case chip(String)
        /// A tinted band from `startMs` to `endMs`.
        case range
    }

    var id: String
    var kind: Kind
    var startMs: Int
    var endMs: Int
}

/// Extension point: a source of timeline decorations. Register one in `ReplayTimelineDecorations.all`.
@MainActor
protocol ReplayTimelineDecoration {
    func items(for context: ReplayContext, durationMs: Int) -> [ReplayTimelineDecorationItem]
}

@MainActor
enum ReplayTimelineDecorations {
    /// Empty until gap chips (T33) and export ranges (T36) register here.
    static let all: [any ReplayTimelineDecoration] = []

    static func items(for context: ReplayContext, durationMs: Int,
                      from sources: [any ReplayTimelineDecoration] = all) -> [ReplayTimelineDecorationItem] {
        sources.flatMap { $0.items(for: context, durationMs: durationMs) }
    }
}
