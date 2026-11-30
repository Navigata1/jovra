import SwiftUI

/// The score before the current point, over the video (screens.md S10 §2, dark variant): "Jon 4 30 / Alex 3 15",
/// a ball beside the server. Derived from the fold at the playhead, never typed in.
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
                ViewThatFits(in: .horizontal) {
                    rows(useTeamLetters: false).fixedSize(horizontal: true, vertical: false)
                    rows(useTeamLetters: true)
                }
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.jovra(.textOnEditorial))
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, Space.x1 + Space.half)
        .padding(.vertical, Space.x1)
        .background(Color.jovra(.editorial), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spoken))
        .accessibilityIdentifier("replay.scoreboard")
        .layoutPriority(2)
    }

    /// Keep both point values and the server visible, including when a long player name cannot fit.
    private func rows(useTeamLetters: Bool) -> some View {
        Grid(alignment: .leading, horizontalSpacing: Space.x1 + Space.half, verticalSpacing: Space.half) {
            ForEach(state.rows, id: \.side) { row in
                GridRow {
                    HStack(spacing: Space.half) {
                        Text(verbatim: useTeamLetters ? row.side.rawValue : row.name)
                            .fixedSize(horizontal: true, vertical: false)
                        Image(systemName: "tennisball.fill")
                            .font(.caption2)
                            .foregroundStyle(.jovra(.accent))
                            .opacity(row.isServing ? 1 : 0)
                            .accessibilityHidden(true)
                    }
                    Text(verbatim: JovraFormat.count(row.games))
                        .monospacedDigit()
                        .fixedSize(horizontal: true, vertical: false)
                        .gridColumnAlignment(.trailing)
                    Text(verbatim: row.points)
                        .monospacedDigit()
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(.jovra(.accent))
                        .gridColumnAlignment(.trailing)
                }
            }
        }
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
