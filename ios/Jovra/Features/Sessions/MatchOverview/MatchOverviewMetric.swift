import JovraCore
import SwiftUI

/// A count never becomes an invented percentage. The engine's denominator and method remain inspectable.
struct MatchOverviewMetric: View {
    var label: String
    var stat: DerivedStat?
    var definition: String
    @State private var showingDetails = false

    var body: some View {
        Button { showingDetails = true } label: {
            VStack(alignment: .leading, spacing: Space.x1) {
                Text(label).font(.jovraLabel)
                value.font(.jovraMetricLarge)
                if case .ratio(let ratio) = stat?.value, ratio.d > 0 {
                    Text(String(localized: "\(ratio.n) of \(ratio.d)", table: "Sessions.MatchOverview"))
                        .font(.jovraLabel)
                }
                evidence
            }
            .foregroundStyle(.jovra(.textPrimary))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: HitTarget.minimum, alignment: .leading)
            .jovraCard()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Shows the fraction, definition and source", tableName: "Sessions.MatchOverview"))
        .sheet(isPresented: $showingDetails) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x2) {
                    Text(label).font(.jovraHeadline).accessibilityAddTraits(.isHeader)
                    value.font(.jovraMetricLarge)
                    if case .ratio(let ratio) = stat?.value, ratio.d > 0 {
                        Text(String(localized: "\(ratio.n) of \(ratio.d)", table: "Sessions.MatchOverview"))
                    }
                    Text(definition).font(.jovraBody)
                    if let stat, stat.value != nil {
                        Text(String(localized: "Based on \(stat.evidence.contributingPointIDs.count) points", table: "Sessions.MatchOverview"))
                    }
                    evidence
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(Space.screenMargin)
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(Color.jovra(.surface))
        }
    }

    @ViewBuilder private var value: some View {
        switch stat?.value {
        case .count(let count): Text(count.formatted())
        case .ratio(let ratio): Text(verbatim: ratio.display)
        case nil: Text(verbatim: "—").accessibilityLabel(Text("No data", tableName: "Sessions.MatchOverview"))
        }
    }

    @ViewBuilder private var evidence: some View {
        if let evidence = stat?.evidence, stat?.value != nil {
            if evidence.sample { SampleBadge(size: .small) }
            if let method = evidence.provenance { ProvenanceBadge(kind: .provenance(method), size: .small) }
            if evidence.unreviewedCount > 0 {
                Text(String(localized: "Includes \(evidence.unreviewedCount) unreviewed points", table: "Sessions.MatchOverview"))
                    .font(.jovraLabel)
            }
        }
    }
}
