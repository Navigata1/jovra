import JovraCore
import SwiftUI

struct MatchOverviewServerStats: View {
    let snapshot: MatchOverviewSnapshot
    @State private var selectedID: String?

    var body: some View {
        if let player = snapshot.doublesServers.first(where: { $0.id == selectedID }) ?? snapshot.doublesServers.first {
            VStack(alignment: .leading, spacing: Space.x2) {
                Picker(selection: Binding(get: { player.id }, set: { selectedID = $0 })) {
                    ForEach(snapshot.doublesServers, id: \.id) { server in
                        Text(verbatim: server.displayName).tag(server.id)
                    }
                } label: {
                    Text("Server", tableName: "Sessions.MatchOverview")
                }
                .pickerStyle(.menu)
                .frame(minHeight: HitTarget.minimum)
                .accessibilityIdentifier("matchOverview.serverPicker")

                metric("servicePoints", "Service points", "Points played while this player served.", player)
                metric("firstServeIn", "First serves", "First serves in out of service points with known serve results.", player)
                metric("firstServePointsWon", "First-serve points won", "Points the serving team won after this player landed a first serve, out of all such points.", player)
                metric("secondServeIn", "Second serves in", "Second serves in out of this player’s recorded second serves.", player)
                metric("secondServePointsWon", "Points won after a 1st-serve fault", "Points won after a first-serve fault. The denominator includes double faults.", player)
                metric("aces", "Aces", "Aces recorded on this player’s serve.", player)
                metric("doubleFaults", "Double faults", "Double faults recorded on this player’s serve.", player)
                metric("serviceWinners", "Service winners", "Service winners recorded on this player’s serve.", player)
                metric("servicePointsWon", "Service points won", "Points the serving team won out of all points this player served.", player)
            }
        }
    }

    private func metric(_ key: String, _ label: String.LocalizationValue, _ definition: String.LocalizationValue,
                        _ player: MatchOverviewSnapshot.DoublesServer) -> some View {
        MatchOverviewMetric(identifier: "server.\(player.id).\(key)",
                            label: String(localized: label, table: "Sessions.MatchOverview"),
                            stat: snapshot.stat(key, server: player.id),
                            definition: String(localized: definition, table: "Sessions.MatchOverview"))
    }
}
