import SwiftUI

/// Before-point calls or the known final result over the video. Derived from the fold, never typed in.
struct ScoreboardOverlay: View {
    var state: ScoreboardState

    var body: some View {
        Group {
            if let final = state.finalResult {
                VStack(alignment: .leading, spacing: Space.half) {
                    Text("Final result", tableName: "Replay").font(.caption)
                    Text(verbatim: final.playerNames.joined(separator: " · "))
                    if let winner = final.winnerName {
                        Text(String(localized: "\(winner) won", table: "Replay"))
                    }
                    Text(verbatim: final.scoreline).monospacedDigit().foregroundStyle(.jovra(.accent))
                }
            } else {
                Grid(alignment: .leading, horizontalSpacing: Space.x1 + Space.half, verticalSpacing: Space.half) {
                    ForEach(state.rows, id: \.side) { row in
                        GridRow {
                            HStack(spacing: Space.half) {
                                Text(verbatim: row.name)
                                    .lineLimit(1)
                                    .fixedSize()
                                Image(systemName: "tennisball.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.jovra(.accent))
                                    .opacity(row.isServing ? 1 : 0)
                                    .accessibilityHidden(true)
                            }
                            Text(verbatim: JovraFormat.count(row.games))
                                .monospacedDigit()
                                .gridColumnAlignment(.trailing)
                            Text(verbatim: row.points)
                                .monospacedDigit()
                                .foregroundStyle(.jovra(.accent))
                                .gridColumnAlignment(.trailing)
                        }
                    }
                }
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.jovra(.textOnEditorial))
        // The overlay sits on the picture: it stops growing before it would cover the court.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, Space.x1 + Space.half)
        .padding(.vertical, Space.x1)
        .background(Color.jovra(.videoScrim), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spoken))
        .accessibilityIdentifier("replay.scoreboard")
    }

    /// "Jon 4 games, 30. Alex 3 games, 15. Alex serving."
    private var spoken: String {
        if let final = state.finalResult {
            var parts = [String(localized: "Final result", table: "Replay"), final.playerNames.joined(separator: ", ")]
            if let winner = final.winnerName { parts.append(String(localized: "\(winner) won", table: "Replay")) }
            parts.append(final.scoreline)
            return parts.joined(separator: ". ")
        }
        var parts = state.rows.map { row in
            String(localized: "\(row.name) \(JovraFormat.count(row.games)) games, \(row.points)", table: "Replay",
                   comment: "VoiceOver: one scoreboard row, e.g. “Jon 4 games, 30”")
        }
        if let server = state.rows.first(where: \.isServing) {
            parts.append(String(localized: "\(server.name) serving", table: "Replay"))
        }
        return parts.joined(separator: ". ")
    }
}
