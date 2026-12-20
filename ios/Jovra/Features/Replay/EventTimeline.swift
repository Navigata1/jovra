import JovraCore
import SwiftUI

/// The whole-session event timeline (screens.md S10 §3, user stories 153 and 164). Markers by shape: a filled circle
/// is a point with its outcome set, a ring needs review, a diamond is a mark; the current point is an enlarged
/// chartreuse ring on the playhead line. Tap or drag sideways anywhere to scrub, with or without events there.
/// VoiceOver adjusts it one point at a time and reads the point ("Point 42, 4–3, 30–15, …").
struct EventTimeline: View {
    var points: [ReplayPoint]
    var rotorPoints: [ReplayPoint]? = nil
    var marks: [Int]
    var current: ReplayPoint?
    var playheadMs: Int
    var durationMs: Int
    var decorations: [ReplayTimelineDecorationItem] = []
    var onScrub: (Int) -> Void
    var onScrubEnded: (Int) -> Void
    var onSelectPoint: (ReplayPoint) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    static let markerSize: CGFloat = 9
    static let currentSize: CGFloat = 20
    private static let inset: CGFloat = currentSize / 2

    var body: some View {
        VStack(alignment: .leading, spacing: Space.half) {
            if !actionChips.isEmpty {
                ReplayTimelineChipRow(chips: actionChips, units: units, inset: Self.inset)
            }
            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.jovra(.separator)).frame(height: 2)
                    decorationLayer(width: width)
                    Canvas { context, size in draw(in: &context, size: size) }
                        .accessibilityHidden(true)
                    playhead(width: width)
                }
                .frame(maxHeight: .infinity)
                .accessibilityHidden(true) // Native semantics below describe this same drawing.
                .contentShape(Rectangle())
                .gesture(TimelinePanGesture(width: width, frameCount: units, inset: Self.inset,
                                            onScrub: onScrub, onScrubEnded: onScrubEnded))
                .simultaneousGesture(SpatialTapGesture().onEnded { value in
                    if let target = TimelineScrubInteraction.frame(at: value.location.x, width: width,
                                                                   frameCount: units, inset: Self.inset) {
                        onScrubEnded(target)
                    }
                })
            }
            .frame(height: HitTarget.minimum)
            .overlay {
                ReplayTimelineAccessibility(points: rotorPoints ?? points, current: current, durationMs: durationMs,
                    value: spokenValue, onStep: step, onSelect: onSelectPoint)
            }
            labels
        }
    }

    /// The timeline maps milliseconds onto its width, so the scrub gesture works in milliseconds.
    private var units: Int { max(durationMs, 1) + 1 }

    private var spokenValue: String {
        let time = String(localized: "\(JovraFormat.clock(seconds: Double(playheadMs) / 1_000)) of \(JovraFormat.clock(seconds: Double(durationMs) / 1_000))",
                          table: "Replay", comment: "VoiceOver: the playhead, e.g. “12:46 of 54:00”")
        guard let current else { return time }
        return current.spokenLabel
    }

    private func step(_ delta: Int) {
        guard !points.isEmpty else {
            let target = min(max(0, playheadMs + delta * 1_000), durationMs)
            onScrubEnded(target)
            return
        }
        let target: ReplayPoint?
        if let current, let position = points.firstIndex(where: { $0.id == current.id }) {
            let next = position + delta
            target = points.indices.contains(next) ? points[next] : nil
        } else {
            target = delta > 0 ? points.first { ($0.startMs ?? 0) > playheadMs } : points.last { ($0.startMs ?? 0) < playheadMs }
        }
        if let target { onSelectPoint(target) }
    }

    private func x(_ ms: Int, width: CGFloat) -> CGFloat {
        TimelineScrubInteraction.thumbCentre(frame: ms, frameCount: units, width: width, inset: Self.inset)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let mid = size.height / 2
        let ink = Color.jovra(.textPrimary)
        let attention = Color.jovra(.attentionInk)
        let side = Self.markerSize
        for mark in marks {
            let centre = CGPoint(x: x(mark, width: size.width), y: mid)
            var diamond = Path()
            diamond.move(to: CGPoint(x: centre.x, y: centre.y - side / 2 - 1))
            diamond.addLine(to: CGPoint(x: centre.x + side / 2 + 1, y: centre.y))
            diamond.addLine(to: CGPoint(x: centre.x, y: centre.y + side / 2 + 1))
            diamond.addLine(to: CGPoint(x: centre.x - side / 2 - 1, y: centre.y))
            diamond.closeSubpath()
            context.stroke(diamond, with: .color(.jovra(.textSecondary)), lineWidth: 1.5)
        }
        // A long match has more points than the track has room for dots: settled points become thin ticks so each
        // stays distinct, and the rings that need review are drawn on top, where they are never hidden.
        let starts = points.compactMap(\.startMs)
        let spacing = starts.count > 1 ? size.width / CGFloat(starts.count) : size.width
        let dense = spacing < side * 1.5
        for point in points where point.id != current?.id && !point.needsReview {
            guard let start = point.startMs else { continue }
            let centreX = x(start, width: size.width)
            if dense {
                context.fill(Path(CGRect(x: centreX - 0.75, y: mid - 6, width: 1.5, height: 12)), with: .color(ink.opacity(0.7)))
            } else {
                context.fill(Path(ellipseIn: CGRect(x: centreX - side / 2, y: mid - side / 2, width: side, height: side)), with: .color(ink))
            }
        }
        for point in points where point.id != current?.id && point.needsReview {
            guard let start = point.startMs else { continue }
            let rect = CGRect(x: x(start, width: size.width) - side / 2, y: mid - side / 2, width: side, height: side)
            context.fill(Path(ellipseIn: rect), with: .color(.jovra(.background)))
            context.stroke(Path(ellipseIn: rect.insetBy(dx: 0.75, dy: 0.75)), with: .color(attention), lineWidth: 2)
        }
    }

    /// Chips with an action are buttons in their own row above the track, outside the scrub gesture.
    private var actionChips: [ReplayTimelineDecorationItem] {
        decorations.filter { if case .chip = $0.kind { $0.action != nil } else { false } }
    }

    @ViewBuilder private func decorationLayer(width: CGFloat) -> some View {
        ForEach(decorations.filter { item in if case .chip = item.kind { item.action == nil } else { true } }) { item in
            switch item.kind {
            case .skipped:
                Rectangle()
                    .fill(Color.jovra(item.isActive ? .accent : .textSecondary).opacity(item.isActive ? 0.55 : 0.22))
                    .frame(width: max(1, x(item.endMs, width: width) - x(item.startMs, width: width)), height: 12)
                    .offset(x: x(item.startMs, width: width))
            case .range:
                Capsule()
                    .fill(Color.jovra(.accent).opacity(0.45))
                    .frame(width: max(4, x(item.endMs, width: width) - x(item.startMs, width: width)), height: 8)
                    .offset(x: x(item.startMs, width: width))
            case .chip(let text):
                Text(verbatim: text)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, Space.half)
                    .background(Color.jovra(.surfaceSunken), in: Capsule())
                    .offset(x: x(item.startMs, width: width), y: -14)
            }
        }
        .accessibilityHidden(true)
    }

    private func playhead(width: CGFloat) -> some View {
        let position = x(playheadMs, width: width)
        return ZStack {
            Rectangle()
                .fill(Color.jovra(.textPrimary))
                .frame(width: 1.5, height: HitTarget.minimum - Space.x1)
            Circle()
                .fill(Color.jovra(.accent))
                .overlay(Circle().strokeBorder(Color.jovra(.textPrimary), lineWidth: 2))
                .frame(width: Self.currentSize, height: Self.currentSize)
                .overlay {
                    if current?.needsReview == true {
                        Circle().fill(Color.jovra(.attentionInk)).frame(width: 6, height: 6)
                    }
                }
        }
        .frame(width: Self.currentSize)
        .offset(x: position - Self.currentSize / 2)
        .accessibilityHidden(true)
    }

    /// 0:00, a label every ten minutes (or a step that suits a short video), and the end.
    private var labels: some View {
        TimelineTickLabelLayout(times: tickTimes, units: units, inset: Self.inset,
                                minimumHeight: dynamicTypeSize.isAccessibilitySize ? 44 : 18) {
            ForEach(tickTimes, id: \.self) { ms in
                Text(verbatim: JovraFormat.clock(seconds: Double(ms) / 1_000)).fixedSize()
            }
        }
        .font(.jovraCaption.monospacedDigit())
        .foregroundStyle(.jovra(.textSecondary))
        .accessibilityElement(children: .combine)
    }

    private var tickTimes: [Int] {
        guard durationMs > 0 else { return [0] }
        // At the largest text sizes only the ends fit.
        if dynamicTypeSize >= .xxxLarge { return [0, durationMs] }
        let steps = [10_000, 30_000, 60_000, 300_000, 600_000, 900_000, 1_800_000]
        let step = steps.first { durationMs / $0 <= 5 } ?? 3_600_000
        var times = Array(stride(from: 0, to: durationMs, by: step))
        if let last = times.last, durationMs - last < step / 2, times.count > 1 { times.removeLast() }
        return times + [durationMs]
    }
}

/// Reserve the actual endpoint text's natural height while retaining its minimum row and tick positions.
private struct TimelineTickLabelLayout: Layout {
    var times: [Int]
    var units: Int
    var inset: CGFloat
    var minimumHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let naturalWidth = sizes.map(\.width).max() ?? 0
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? naturalWidth
        return CGSize(width: width, height: max(minimumHeight, sizes.map(\.height).max() ?? 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (time, subview) in zip(times, subviews) {
            let size = subview.sizeThatFits(.unspecified)
            let centre = TimelineScrubInteraction.thumbCentre(frame: time, frameCount: units,
                                                              width: bounds.width, inset: inset)
            let left = min(max(0, centre - size.width / 2), bounds.width - size.width)
            subview.place(at: CGPoint(x: bounds.minX + left, y: bounds.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(size))
        }
    }
}

/// The readout under the timeline: "12:46 / 54:00", the playhead and the session's length.
struct ReplayTimeReadout: View {
    var playheadMs: Int
    var durationMs: Int

    var body: some View {
        Text(verbatim: Self.text(playheadMs: playheadMs, durationMs: durationMs))
            .font(.jovraTimecode.weight(.semibold))
            .foregroundStyle(.jovra(.textPrimary))
            .accessibilityIdentifier("replay.time")
    }

    static func text(playheadMs: Int, durationMs: Int) -> String {
        JovraFormat.clock(seconds: Double(playheadMs) / 1_000) + " / " + JovraFormat.clock(seconds: Double(durationMs) / 1_000)
    }
}
