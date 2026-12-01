import SwiftUI

/// A dash stays visible, while its text node has room for the localized spoken representation.
struct MatchOverviewNoDataValue: View {
    var label: Text = Text("No data", tableName: "Sessions.MatchOverview")

    var body: some View {
        ZStack(alignment: .topLeading) {
            label.hidden().accessibilityHidden(true)
            Text(verbatim: "—")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .accessibilityLabel(label)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
