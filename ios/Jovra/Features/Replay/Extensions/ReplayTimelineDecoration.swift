import Foundation

/// One mark a later ticket adds to the event timeline: a skipped-time chip ("+0:42", N7), a skipped band or a
/// highlighted range (an export range, T36). Times are session milliseconds.
struct ReplayTimelineDecorationItem: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// A short labelled chip at `startMs`. With an `action` it is a button in the chip row above the track,
        /// centred on `startMs`–`endMs`.
        case chip(String)
        /// A tinted band from `startMs` to `endMs`.
        case range
        /// Time a cut of the video skips (rally-only playback, N7): a muted band from `startMs` to `endMs`, in the
        /// accent colour while `isActive`.
        case skipped
    }

    /// What tapping a chip does. Equal when the ids are equal, so the item stays `Equatable`.
    struct Action: Equatable, Sendable {
        var id: String
        var perform: @MainActor @Sendable () -> Void

        static func == (lhs: Action, rhs: Action) -> Bool { lhs.id == rhs.id }
    }

    var id: String
    var kind: Kind
    var startMs: Int
    var endMs: Int
    /// What VoiceOver reads for a chip with an action ("Skipped 42 seconds, show").
    var accessibilityLabel: String? = nil
    var action: Action? = nil
    /// Drawn in the accent colour: the chip or band that is playing now.
    var isActive = false
    /// Chips that do not all fit are placed in this order (lowest first); the rest are left out.
    var priority = 0
}

/// Extension point: a source of timeline decorations. Register one in `ReplayTimelineDecorations.all`.
@MainActor
protocol ReplayTimelineDecoration {
    func items(for context: ReplayContext, durationMs: Int) -> [ReplayTimelineDecorationItem]
}

@MainActor
enum ReplayTimelineDecorations {
    /// Empty until a ticket registers a source: rally-only skipped time (T33), export ranges (T36).
    static let all: [any ReplayTimelineDecoration] = []

    static func items(for context: ReplayContext, durationMs: Int,
                      from sources: [any ReplayTimelineDecoration] = all) -> [ReplayTimelineDecorationItem] {
        sources.flatMap { $0.items(for: context, durationMs: durationMs) }
    }
}

/// Which actionable chips fit in the chip row: each placed in priority order where it overlaps none placed before.
enum ReplayTimelineChipPlacement {
    struct Placed: Equatable {
        var id: String
        /// The chip's leading edge in the row.
        var x: CGFloat
        var width: CGFloat
    }

    /// - Parameters:
    ///   - centres: each chip's preferred centre in the row, by id.
    ///   - widths: each chip's width, by id.
    static func place(_ items: [ReplayTimelineDecorationItem], centres: [String: CGFloat], widths: [String: CGFloat],
                      rowWidth: CGFloat, spacing: CGFloat) -> [Placed] {
        var placed: [Placed] = []
        let ordered = items.enumerated().sorted { ($0.element.priority, $0.offset) < ($1.element.priority, $1.offset) }
        for (_, item) in ordered {
            guard let centre = centres[item.id], let width = widths[item.id], width <= rowWidth else { continue }
            let x = min(max(0, centre - width / 2), rowWidth - width)
            let clashes = placed.contains { x < $0.x + $0.width + spacing && $0.x < x + width + spacing }
            if !clashes { placed.append(Placed(id: item.id, x: x, width: width)) }
        }
        return placed.sorted { $0.x < $1.x }
    }
}
