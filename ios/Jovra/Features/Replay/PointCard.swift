import JovraCore
import SwiftUI

/// The current point (screens.md S10 §7, user stories 161–163): "Point 42 · 8 shots", its set, game, server and
/// score, its status, two equal winner buttons, Edit point and Save clip, and the collapsed Point details.
struct PointCard: View {
    var point: ReplayPoint
    var nameA: String
    var nameB: String
    var isSample: Bool
    var isWorking: Bool
    var onWinner: (Side) -> Void
    /// Nil while this build has no point editor (W1-03): the card then offers Save clip alone.
    var onEdit: (() -> Void)?
    var onSaveClip: () -> Void

    @State private var showsDetails = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            header
            outcomes
            actions
            details
        }
        .jovraCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("replay.pointCard")
    }

    private var header: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.x1))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Space.x1))
        return layout {
            VStack(alignment: .leading, spacing: Space.half) {
                Text(verbatim: point.title)
                    .font(.jovraHeadline)
                    .foregroundStyle(.jovra(.textPrimary))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("replay.point.title")
                Text(verbatim: point.detail)
                    .font(.jovraLabel)
                    .foregroundStyle(.jovra(.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("replay.point.detail")
            }
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: Space.x1) }
            badges
        }
    }

    @ViewBuilder private var badges: some View {
        VStack(alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing, spacing: Space.half) {
            if point.needsReview {
                StatusPill(text: String(localized: "Needs review", table: "Replay"), tone: .attention)
                    .accessibilityIdentifier("replay.point.needsReview")
            }
            if point.isEstimated {
                ProvenanceBadge(kind: .provenance(.estimated), size: .small)
                    .accessibilityIdentifier("replay.point.estimated")
            }
            if isSample {
                SampleBadge(size: .small).accessibilityIdentifier("replay.point.sample")
            }
        }
    }

    /// Two equal buttons. The effective winner is filled with a check; a winner that still needs review is a
    /// dashed suggestion; with no winner both are outlined.
    private var outcomes: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: Space.x1))
            : AnyLayout(HStackLayout(spacing: Space.x1 + Space.half))
        return layout {
            outcomeButton(.a, name: nameA)
            outcomeButton(.b, name: nameB)
        }
        .disabled(isWorking)
    }

    private func outcomeButton(_ side: Side, name: String) -> some View {
        let chosen = point.winner == side
        let suggested = chosen && point.needsReview
        let filled = chosen && !suggested
        let shape = RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
        return Button { onWinner(side) } label: {
            VStack(spacing: 2) {
                HStack(spacing: Space.half) {
                    if filled { Image(systemName: "checkmark").font(.body.weight(.bold)).accessibilityHidden(true) }
                    Text(String(localized: "\(name) won", table: "Replay"))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.headline)
                if suggested {
                    Text("Suggested", tableName: "Replay")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.jovra(.textSecondary))
                }
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(.jovra(filled ? .onPrimaryFill : .textPrimary))
            .padding(.horizontal, Space.x1)
            .padding(.vertical, Space.x1 + Space.half)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(filled ? Color.jovra(.primaryFill) : Color.jovra(.surface), in: shape)
            .overlay {
                if !filled {
                    shape.strokeBorder(Color.jovra(suggested ? .attentionInk : .separator),
                                       style: StrokeStyle(lineWidth: suggested ? 2 : 1.5, dash: suggested ? [6, 4] : []))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityValue(Text(chosen ? (suggested ? String(localized: "Suggested", table: "Replay")
                                                     : String(localized: "Selected", table: "Replay")) : ""))
        .accessibilityAddTraits(filled ? .isSelected : [])
        .accessibilityIdentifier("replay.outcome." + side.rawValue)
    }

    private var actions: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: Space.x1))
            : AnyLayout(HStackLayout(spacing: Space.x1 + Space.half))
        return layout {
            if let onEdit {
                Button(action: onEdit) {
                    Label { Text("Edit point", tableName: "Replay") } icon: { Image(systemName: "pencil") }
                }
                .buttonStyle(JovraButtonStyle(kind: .secondary, fullWidth: true))
                .accessibilityIdentifier("replay.editPoint")
            }
            Button(action: onSaveClip) {
                Label { Text("Save clip", tableName: "Replay") } icon: { Image(systemName: "square.and.arrow.up") }
            }
            .buttonStyle(JovraButtonStyle(kind: .accent, fullWidth: true))
            .accessibilityIdentifier("replay.saveClip")
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            Divider().overlay(Color.jovra(.separator))
            Button {
                showsDetails.toggle()
            } label: {
                HStack {
                    Text("Point details", tableName: "Replay").font(.headline)
                    Spacer(minLength: Space.x1)
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(showsDetails ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.jovra(.textPrimary))
                .frame(minHeight: HitTarget.minimum)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(Text(showsDetails ? String(localized: "Expanded", table: "Replay")
                                                  : String(localized: "Collapsed", table: "Replay")))
            .accessibilityIdentifier("replay.pointDetails")
            if showsDetails {
                detailRow(String(localized: "How it ended", table: "Replay"), point.endTypeText)
                detailRow(String(localized: "Serve", table: "Replay"), point.serveText)
                detailRow(String(localized: "Your decision", table: "Replay"), decisionText)
            }
        }
    }

    private var decisionText: String {
        let source = ProvenanceBadge(kind: .provenance(point.provenance)).title
        guard let winner = point.winnerName else { return source }
        return String(localized: "\(winner) won", table: "Replay") + " · " + source
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: title).foregroundStyle(.jovra(.textSecondary))
                Spacer(minLength: Space.x1)
                Text(verbatim: value).foregroundStyle(.jovra(.textPrimary))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).foregroundStyle(.jovra(.textSecondary)).fixedSize(horizontal: false, vertical: true)
                Text(verbatim: value).foregroundStyle(.jovra(.textPrimary)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.jovraBody)
        .accessibilityElement(children: .combine)
    }
}

/// The card shown when the session has no points yet, or the playhead is past the last one: mark the point that
/// ends at the playhead (screens.md S10 States, "No points").
struct MarkPointCard: View {
    var isEmpty: Bool
    var nameA: String
    var nameB: String
    var isWorking: Bool
    var onWinner: (Side) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text(isEmpty ? String(localized: "No points yet", table: "Replay") : String(localized: "Mark the next point", table: "Replay"))
                .font(.jovraHeadline)
                .foregroundStyle(.jovra(.textPrimary))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text("Play to where the point ends, then choose who won it.", tableName: "Replay")
                .font(.jovraBody)
                .foregroundStyle(.jovra(.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: Space.x1))
                : AnyLayout(HStackLayout(spacing: Space.x1 + Space.half))
            layout {
                Button(String(localized: "\(nameA) won", table: "Replay")) { onWinner(.a) }
                    .buttonStyle(JovraButtonStyle(kind: .secondary, fullWidth: true))
                    .accessibilityIdentifier("replay.mark.A")
                Button(String(localized: "\(nameB) won", table: "Replay")) { onWinner(.b) }
                    .buttonStyle(JovraButtonStyle(kind: .secondary, fullWidth: true))
                    .accessibilityIdentifier("replay.mark.B")
            }
            .disabled(isWorking)
        }
        .jovraCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("replay.markCard")
    }
}
