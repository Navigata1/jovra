import SwiftUI

/// One rally's hits in time: the space between two numbers is the time between two hits. Tapping one takes the
/// video there.
struct HitStrip: View {
    var rally: RallyTimeline.Rally
    var selectedHitID: Int?
    var onSelect: (RallyTimeline.Hit) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let discSize: CGFloat = 32

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(Array(rally.hits.enumerated()), id: \.element.id) { index, hit in
                        if index > 0 {
                            Rectangle()
                                .fill(Color.jovra(.separator))
                                .frame(width: spacing(before: index), height: 2)
                                .accessibilityHidden(true)
                        }
                        button(hit).id(hit.id)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .onChange(of: selectedHitID) { _, id in
                guard let id else { return }
                withAnimation(Motion.standard.animation(reduceMotion: reduceMotion)) { scroll.scrollTo(id, anchor: .center) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Hits in this rally", tableName: "Replay.Rallies"))
        .accessibilityIdentifier("rallies.hits")
    }

    private func button(_ hit: RallyTimeline.Hit) -> some View {
        let isSelected = hit.id == selectedHitID
        return Button { onSelect(hit) } label: {
            disc(hit)
                .overlay {
                    if isSelected { Circle().strokeBorder(Color.jovra(.accentInk), lineWidth: 3).padding(-5) }
                }
                .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label(hit))
        .accessibilityValue(RallyText.verdict(hit))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("rallies.hit.\(position(hit))")
    }

    /// Not checked is an outline, confirmed is filled, not a hit is a dashed cross: shape says it, colour only helps.
    @ViewBuilder private func disc(_ hit: RallyTimeline.Hit) -> some View {
        Group {
            if hit.verdict == .rejected {
                Image(systemName: "xmark").foregroundStyle(.jovra(.textSecondary))
            } else {
                Text(verbatim: JovraFormat.count(number(hit)))
                    .foregroundStyle(.jovra(hit.verdict == .confirmed ? .onPrimaryFill : .textPrimary))
            }
        }
        .font(.footnote.weight(.semibold).monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(width: Self.discSize, height: Self.discSize)
        .background(hit.verdict == .confirmed ? Color.jovra(.primaryFill) : .clear, in: Circle())
        .overlay {
            if hit.verdict != .confirmed {
                Circle().strokeBorder(Color.jovra(.textSecondary),
                                      style: StrokeStyle(lineWidth: 1.5, dash: hit.verdict == .rejected ? [3, 3] : []))
            }
        }
    }

    /// Where the hit stands among all heard, so its name does not change while the player decides.
    private func position(_ hit: RallyTimeline.Hit) -> Int { (rally.hits.firstIndex { $0.id == hit.id } ?? 0) + 1 }

    /// Its number among the hits that count.
    private func number(_ hit: RallyTimeline.Hit) -> Int { rally.counted.filter { $0.tMs <= hit.tMs }.count }

    private func label(_ hit: RallyTimeline.Hit) -> String {
        let time = JovraFormat.seconds(ms: hit.tMs - rally.startMs)
        guard hit.verdict != .rejected else {
            return String(localized: "Sound, \(time) into the rally", table: "Replay.Rallies")
        }
        return String(localized: "Hit \(JovraFormat.count(number(hit))), \(time) into the rally", table: "Replay.Rallies")
    }

    // MARK: Time to distance

    private static let narrowestScale: CGFloat = 0.036

    /// Points for each millisecond: one scale for the whole rally, wide enough that no two targets overlap.
    private var scale: CGFloat {
        let gaps = zip(rally.hits, rally.hits.dropFirst()).map { $1.tMs - $0.tMs }
        return max(Self.narrowestScale, HitTarget.minimum / CGFloat(max(1, gaps.min() ?? 1_000)))
    }

    private func spacing(before index: Int) -> CGFloat {
        max(0, CGFloat(rally.hits[index].tMs - rally.hits[index - 1].tMs) * scale - HitTarget.minimum)
    }
}
