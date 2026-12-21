import SwiftUI
import UIKit

/// The row of tappable timeline chips above the event timeline ("+0:42", N7). Each sits over the middle of its
/// stretch; where they would overlap, the chips earlier in priority keep their place and the rest are left out.
/// Chip text grows with Dynamic Type like any other text: at the largest sizes fewer chips fit, and the one
/// showing and the ones nearest the playhead keep their place.
struct ReplayTimelineChipRow: View {
    var chips: [ReplayTimelineDecorationItem]
    var units: Int
    var inset: CGFloat

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let spacing: CGFloat = Space.half

    var body: some View {
        GeometryReader { proxy in
            let placed = ReplayTimelineChipPlacement.place(chips, centres: centres(width: proxy.size.width),
                                                           widths: widths, rowWidth: proxy.size.width,
                                                           spacing: Self.spacing)
            let byID = Dictionary(uniqueKeysWithValues: chips.map { ($0.id, $0) })
            ZStack(alignment: .leading) {
                ForEach(placed, id: \.id) { slot in
                    if let item = byID[slot.id] { chip(item).frame(width: slot.width).offset(x: slot.x) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(height: rowHeight)
        .accessibilityElement(children: .contain)
    }

    private func chip(_ item: ReplayTimelineDecorationItem) -> some View {
        Button { item.action?.perform() } label: {
            Text(verbatim: title(item))
                .font(.caption.weight(.semibold).monospacedDigit())
                .fixedSize()
                .padding(.horizontal, Space.x1)
                .padding(.vertical, Space.half)
                .foregroundStyle(.jovra(item.isActive ? .onPrimaryFill : .textPrimary))
                .background(Capsule().fill(Color.jovra(item.isActive ? .primaryFill : .surfaceSunken)))
                .overlay {
                    if !item.isActive { Capsule().strokeBorder(Color.jovra(.separator), lineWidth: 1) }
                }
                .frame(minWidth: HitTarget.minimum, minHeight: HitTarget.minimum)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: item.accessibilityLabel ?? title(item)))
        .accessibilityAddTraits(item.isActive ? .isSelected : [])
        .accessibilityIdentifier(item.id)
    }

    private func title(_ item: ReplayTimelineDecorationItem) -> String {
        if case .chip(let text) = item.kind { return text }
        return ""
    }

    private func centres(width: CGFloat) -> [String: CGFloat] {
        Dictionary(uniqueKeysWithValues: chips.map { item in
            let mid = (item.startMs + item.endMs) / 2
            return (item.id, TimelineScrubInteraction.thumbCentre(frame: mid, frameCount: units, width: width, inset: inset))
        })
    }

    /// The chip font at the current text size, measured before layout so chips can be placed.
    private var font: UIFont {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(dynamicTypeSize))
        let base = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
        return UIFont.monospacedDigitSystemFont(ofSize: base.pointSize, weight: .semibold)
    }

    /// At least 44 pt, taller when the text is.
    private var rowHeight: CGFloat {
        max(HitTarget.minimum, ceil(font.lineHeight) + 2 * Space.half + 2)
    }

    /// Each chip's width from its text at the current text size, so placement happens before layout.
    private var widths: [String: CGFloat] {
        let font = font
        return Dictionary(uniqueKeysWithValues: chips.map { item in
            let text = (title(item) as NSString).size(withAttributes: [.font: font]).width
            return (item.id, max(HitTarget.minimum, ceil(text) + 2 * Space.x1 + 4))
        })
    }
}
