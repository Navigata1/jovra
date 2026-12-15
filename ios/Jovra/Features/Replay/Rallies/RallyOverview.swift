import SwiftUI

/// Every rally across the recording: a bar where it was played, as tall as its hits. Tapping goes to the nearest
/// one; VoiceOver steps through them as one adjustable control.
struct RallyOverview: View, Equatable {
    var timeline: RallyTimeline
    var selected: RallyTimeline.Rally?
    var onSelect: (RallyTimeline.Rally) -> Void

    private static let height: CGFloat = 56
    private static let markerHeight: CGFloat = 8
    private static let minimumBarWidth: CGFloat = 4

    /// Replay redraws with every frame it plays. The bars change only with the rallies or the choice.
    nonisolated static func == (a: Self, b: Self) -> Bool { a.timeline == b.timeline && a.selected == b.selected }

    var body: some View {
        let tallest = max(1, timeline.rallies.map(\.counted.count).max() ?? 1)
        return VStack(alignment: .leading, spacing: Space.half) {
            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack(alignment: .topLeading) {
                    Rectangle()
                        .fill(Color.jovra(.separator))
                        .frame(width: width, height: 1)
                        .offset(y: Self.height - Self.markerHeight)
                    ForEach(timeline.rallies) { rally in bar(rally, width: width, tallest: tallest) }
                }
                .contentShape(Rectangle())
                .onTapGesture { location in
                    guard width > 0 else { return }
                    let ms = Int(location.x / width * CGFloat(timeline.durationMs))
                    if let rally = timeline.nearestRally(to: ms) { onSelect(rally) }
                }
            }
            .frame(height: Self.height)
            HStack {
                Text(verbatim: JovraFormat.clock(seconds: 0))
                Spacer(minLength: Space.x1)
                Text(verbatim: JovraFormat.clock(seconds: Double(timeline.durationMs) / 1_000))
            }
            .font(.jovraCaption.monospacedDigit())
            .foregroundStyle(.jovra(.textSecondary))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Rallies in this recording", tableName: "Replay.Rallies"))
        .accessibilityValue(accessibilityValue)
        .accessibilityAdjustableAction { direction in step(direction == .increment ? 1 : -1) }
        .accessibilityIdentifier("rallies.overview")
    }

    private func bar(_ rally: RallyTimeline.Rally, width: CGFloat, tallest: Int) -> some View {
        let scale = width / CGFloat(max(1, timeline.durationMs))
        let isSelected = rally.id == selected?.id
        let barWidth = max(Self.minimumBarWidth, CGFloat(rally.endMs - rally.startMs) * scale)
        let room = Self.height - Self.markerHeight
        let barHeight = max(Self.minimumBarWidth, room * CGFloat(rally.counted.count) / CGFloat(tallest))
        // A rally at the very end keeps its whole bar inside the card.
        let x = min(CGFloat(rally.startMs) * scale, max(0, width - barWidth))
        return ZStack(alignment: .topLeading) {
            UnevenRoundedRectangle(topLeadingRadius: 2, topTrailingRadius: 2)
                .fill(Color.jovra(isSelected ? .accentInk : .textSecondary).opacity(isSelected ? 1 : 0.55))
                .frame(width: barWidth, height: barHeight)
                .offset(x: x, y: room - barHeight)
            if isSelected {
                // The mark under the bar says which one is on screen without relying on colour.
                Circle()
                    .fill(Color.jovra(.accentInk))
                    .frame(width: 5, height: 5)
                    .offset(x: x + barWidth / 2 - 2.5, y: room + 3)
            }
        }
    }

    private var accessibilityValue: String {
        guard let selected, let index = timeline.rallies.firstIndex(where: { $0.id == selected.id }) else { return "" }
        return String(localized: "Rally \(JovraFormat.count(index + 1)) of \(JovraFormat.count(timeline.rallies.count)), \(RallyText.summary(selected))",
                      table: "Replay.Rallies")
    }

    private func step(_ offset: Int) {
        guard let index = timeline.rallies.firstIndex(where: { $0.id == selected?.id }),
              timeline.rallies.indices.contains(index + offset) else { return }
        onSelect(timeline.rallies[index + offset])
    }
}
