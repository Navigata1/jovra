import SwiftUI

/// The missing metric keeps its visual dash and localized spoken availability.
struct MatchOverviewNoDataValue: View {
    var label: Text = Text("No data", tableName: "Sessions.MatchOverview")

    var body: some View {
        Text(verbatim: "—").accessibilityLabel(label)
    }
}
