import SwiftUI

/// Present the localized value as a single static element across its available row.
/// A label applied to the dash itself inherits only the glyph's accessibility bounds.
struct MatchOverviewNoDataValue: View {
    var label: Text = Text("No data", tableName: "Sessions.MatchOverview")

    var body: some View {
        ZStack(alignment: .topLeading) {
            label.hidden()
            Text(verbatim: "—")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(.accessibility, Rectangle().inset(by: -2))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(label)
    }
}
