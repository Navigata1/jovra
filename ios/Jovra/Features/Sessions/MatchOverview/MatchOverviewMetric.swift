import JovraCore
import SwiftUI

/// A count never becomes an invented percentage. The engine's denominator and method remain inspectable.
struct MatchOverviewMetric: View {
    var identifier: String
    var label: String
    var stat: DerivedStat?
    var definition: String
    @State private var showingDetails = false

    var body: some View {
        Button { showingDetails = true } label: {
            VStack(alignment: .leading, spacing: Space.x1) {
                Text(label).font(.jovraLabel)
                value.font(.jovraMetricLarge)
                if let fraction = presentation.fraction { Text(verbatim: fraction).font(.jovraLabel) }
                evidence
            }
            .foregroundStyle(.jovra(.textPrimary))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: HitTarget.minimum, alignment: .leading)
            .jovraCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("matchOverview.metric.\(identifier)")
        .accessibilityElement(children: .combine)
        // The combined control must include the metric title, not just the spoken value.
        .contentShape(.accessibility, Rectangle())
        .accessibilityHint(Text("Shows the fraction, definition and source", tableName: "Sessions.MatchOverview"))
        .sheet(isPresented: $showingDetails) {
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Button(String(localized: "Done", table: "Sessions.MatchOverview")) { showingDetails = false }
                        .buttonStyle(JovraButtonStyle(kind: .secondary))
                        .accessibilityIdentifier("matchOverview.metricDetails.close")
                }
                .padding(.horizontal, Space.screenMargin)
                .padding(.top, Space.x2)
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.x2) {
                        Text(label).font(.jovraHeadline).accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("screen.title")
                        value.font(.jovraMetricLarge)
                            .contentShape(.accessibility, Rectangle().inset(by: -2))
                        if let fraction = presentation.fraction { Text(verbatim: fraction) }
                        Text(definition).font(.jovraBody)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, Space.half)
                            .contentShape(.accessibility, Rectangle())
                        if let stat, stat.value != nil {
                            Text(String(localized: "Based on \(JovraFormat.count(stat.evidence.contributingPointIDs.count)) points", table: "Sessions.MatchOverview"))
                        }
                        evidence
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(Space.screenMargin)
                }
                .accessibilityIdentifier("matchOverview.metricDetails")
            }
            // On iPad the narrow form sheet bisects the underlying score and metric labels.
            .presentationSizing(.page)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationBackground(Color.jovra(.surface))
        }
    }

    private var presentation: MatchOverviewMetricPresentation { .init(stat) }
    @ViewBuilder private var value: some View {
        if presentation.value == "—" {
            MatchOverviewNoDataValue()
        } else { Text(verbatim: presentation.value) }
    }

    @ViewBuilder private var evidence: some View {
        if let evidence = stat?.evidence, stat?.value != nil {
            if evidence.sample { SampleBadge(size: .small) }
            if let method = evidence.provenance { ProvenanceBadge(kind: .provenance(method), size: .small) }
            if evidence.unreviewedCount > 0 {
                Text(String(localized: "Includes \(JovraFormat.count(evidence.unreviewedCount)) unreviewed points", table: "Sessions.MatchOverview"))
                    .font(.jovraLabel)
            }
        }
    }
}
