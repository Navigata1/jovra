import Accessibility
import Foundation
import Charts
import JovraCore
import SwiftUI

/// All counts use the engine's own trailing windows, including the shorter opening windows.
struct MatchMomentum {
    struct Row: Identifiable {
        let id: Int
        let target: MatchOverviewSnapshot.StoryPoint
        var pointID: PointID? { target.replayID.map { PointID(rawValue: $0) } }
        let setStart: Int?
        let won: Int
        let total: Int
        var balance: Int { won - (total - won) }
        var point: String {
            target.penalty
                ? String(localized: "Penalty point \(JovraFormat.count(target.number))", table: "Sessions.MatchOverview")
                : String(localized: "Point \(JovraFormat.count(target.number))", table: "Sessions.MatchOverview")
        }
        var notice: String? {
            pointID == nil ? String(localized: "\(point) · Replay unavailable", table: "Sessions.MatchOverview") : nil
        }
        var fraction: String { String(localized: "\(won) of \(total)", table: "Sessions.MatchOverview") }
    }

    let player: String
    let opponent: String
    let window: Int
    let rows: [Row]

    init(_ snapshot: MatchOverviewSnapshot) {
        let focus = snapshot.focus
        player = snapshot.sideNames[focus] ?? ""
        opponent = snapshot.sideNames[focus == .a ? .b : .a] ?? ""
        window = snapshot.momentum.window
        guard snapshot.storyPoints.count == snapshot.momentum.series.count else { rows = []; return }
        rows = snapshot.momentum.series.enumerated().map { index, pair in
            let won = focus == .a ? pair.pointsWon : pair.pointsInWindow - pair.pointsWon
            return Row(id: index + 1, target: snapshot.storyPoints[index],
                       setStart: snapshot.setStarts[index + 1], won: won, total: pair.pointsInWindow)
        }
    }

    func score(_ set: TimelineSetRecord, focus: Side) -> String {
        let score = ScoringEngine.scoreline([set], status: .inProgress, winner: focus)
        return String(localized: "\(MatchOverviewLabels.set(index: set.index)) · \(score)", table: "Sessions.MatchOverview")
    }

    var definition: String {
        String(localized: "Across up to \(window) recent points, \(player) leads above zero and \(opponent) leads below.",
               table: "Sessions.MatchOverview")
    }
}

struct MatchMomentumCard: View {
    let snapshot: MatchOverviewSnapshot
    let play: (PointID) -> Void
    @State private var showingTable = false
    @State private var pendingPoint: PointID?
    @State private var unavailable: String?

    var body: some View {
        let story = MatchMomentum(snapshot)
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("Match story", tableName: "Sessions.MatchOverview")
                .font(.jovraHeadline).accessibilityAddTraits(.isHeader)
            Text(story.definition).font(.jovraBody)
            if let latest = story.rows.last, latest.total > 1 {
                Text(String(localized: "\(story.player) won \(latest.won) of the last \(latest.total) points.",
                            table: "Sessions.MatchOverview")).font(.jovraLabel)
            }
            chart(story)
            if let unavailable { Text(unavailable).font(.jovraBody) }
            HStack {
                if let first = story.rows.first { Text(first.point) }
                Spacer()
                if let last = story.rows.last, last.id > 1 { Text(last.point) }
            }
            .font(.jovraLabel)
            if snapshot.setStarts.count > 1 {
                Text("Dashed lines mark new sets.", tableName: "Sessions.MatchOverview").font(.jovraLabel)
            }
            ForEach(snapshot.sets, id: \.index) { set in
                Text(story.score(set, focus: snapshot.focus)).font(.jovraLabel)
            }
            if let duration = snapshot.matchDurationMs {
                Text(String(localized: "Time between recorded points · \(JovraFormat.clock(seconds: Double(duration) / 1_000))",
                            table: "Sessions.MatchOverview")).font(.jovraLabel)
            }
            MomentumEvidence(snapshot: snapshot)
            Button(String(localized: "Show as table", table: "Sessions.MatchOverview")) { showingTable = true }
                .buttonStyle(JovraButtonStyle(kind: .secondary, fullWidth: true))
                .accessibilityIdentifier("matchOverview.momentum.table")
        }
        .fixedSize(horizontal: false, vertical: true)
        .jovraCard()
        .sheet(isPresented: $showingTable, onDismiss: {
            // Wait for the sheet to leave before presenting the full-screen player.
            if let id = pendingPoint {
                pendingPoint = nil
                play(id)
            }
        }) {
            MomentumTable(snapshot: snapshot, story: story) { id in
                pendingPoint = id
                showingTable = false
            }
        }
    }

    private func chart(_ story: MatchMomentum) -> some View {
        Chart {
            RuleMark(y: .value("Balance", 0)).foregroundStyle(Color.jovra(.textSecondary))
            ForEach(story.rows) { row in
                if row.setStart != nil && row.id > 1 {
                    RuleMark(x: .value("Point", Double(row.id) - 0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(Color.jovra(.textSecondary))
                }
                if story.rows.count == 1 {
                    PointMark(x: .value("Point", Double(row.id)), y: .value("Balance", row.balance))
                        .foregroundStyle(Color.jovra(.chartLine))
                } else {
                    LineMark(x: .value("Point", Double(row.id)), y: .value("Balance", row.balance))
                        .foregroundStyle(Color.jovra(.chartLine))
                }
            }
        }
        .chartXScale(domain: 1...Double(max(2, story.rows.count)), range: .plotDimension(padding: 0))
        .chartPlotStyle { plot in
            plot.background { BalanceFill(story: story).accessibilityHidden(true) }
        }
        .chartYScale(domain: -story.window...story.window)
        .chartYAxis {
            AxisMarks(position: .leading, values: [-story.window, 0, story.window]) { _ in
                AxisGridLine().foregroundStyle(Color.jovra(.chartGrid))
                AxisValueLabel().foregroundStyle(Color.jovra(.textSecondary))
            }
        }
        .chartXAxis(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onTapGesture { location in
                        guard let frame = proxy.plotFrame else { return }
                        let plot = geometry[frame]
                        guard plot.contains(location),
                              let x = proxy.value(atX: location.x - plot.minX, as: Double.self),
                              x.isFinite, x >= 1, x <= Double(max(2, story.rows.count)) else { return }
                        let index = story.rows.count == 1 ? 0 : Int(x.rounded()) - 1
                        guard story.rows.indices.contains(index) else { return }
                        let row = story.rows[index]
                        unavailable = row.notice
                        if let id = row.pointID { play(id) }
                    }
            }
        }
        .frame(height: 160)
        .accessibilityElement()
        .accessibilityLabel(Text("Point balance", tableName: "Sessions.MatchOverview"))
        .accessibilityChartDescriptor(MomentumAudioGraph(story: story))
        .accessibilityAction(named: Text("Show as table", tableName: "Sessions.MatchOverview")) {
            showingTable = true
        }
        .accessibilityIdentifier("matchOverview.momentum.chart")
    }
}

/// The chart has explicit, unpadded linear axes. Clip the two tints and the hatch
/// to the same polygon to keep zero crossings aligned with the line between points.
private struct BalanceFill: View {
    let story: MatchMomentum
    var body: some View {
        Canvas { context, size in
            guard story.rows.count > 1, story.window > 0 else { return }
            let mid = size.height / 2
            var area = Path()
            area.move(to: CGPoint(x: 0, y: mid))
            for row in story.rows {
                let x = size.width * CGFloat(row.id - 1) / CGFloat(story.rows.count - 1)
                let y = mid - mid * CGFloat(row.balance) / CGFloat(story.window)
                area.addLine(to: CGPoint(x: x, y: y))
            }
            area.addLine(to: CGPoint(x: size.width, y: mid))
            area.closeSubpath()
            context.clip(to: area)
            context.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: mid)), with: .color(.jovra(.chartArea)))
            context.fill(Path(CGRect(x: 0, y: mid, width: size.width, height: mid)), with: .color(Color.jovra(.clay).opacity(0.22)))
            var stripes = Path()
            for x in stride(from: -mid, through: size.width, by: 6) {
                stripes.move(to: CGPoint(x: x, y: size.height))
                stripes.addLine(to: CGPoint(x: x + mid, y: mid))
            }
            context.stroke(stripes, with: .color(Color.jovra(.textSecondary).opacity(0.65)), lineWidth: 1)
        }
    }
}

private struct MomentumEvidence: View {
    let snapshot: MatchOverviewSnapshot
    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            if snapshot.isSample { SampleBadge(size: .small) }
            if let method = snapshot.points.evidence.provenance { ProvenanceBadge(kind: .provenance(method), size: .small) }
            if snapshot.points.evidence.unreviewedCount > 0 {
                let count = JovraFormat.count(snapshot.points.evidence.unreviewedCount)
                Text(snapshot.points.evidence.provenance == .manual
                     ? String(localized: "\(count) need review", table: "Sessions.MatchOverview")
                     : String(localized: "Includes \(count) unreviewed points", table: "Sessions.MatchOverview"))
                    .font(.jovraLabel)
            }
        }
    }
}

private struct MomentumTable: View {
    let snapshot: MatchOverviewSnapshot
    let story: MatchMomentum
    let play: (PointID) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Button(String(localized: "Done", table: "Sessions.MatchOverview")) { dismiss() }
                .buttonStyle(JovraButtonStyle(kind: .secondary))
                .accessibilityIdentifier("matchOverview.momentum.done")
                .padding(.horizontal, Space.screenMargin)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x2) {
                    Text("Match story", tableName: "Sessions.MatchOverview").font(.jovraHeadline).accessibilityAddTraits(.isHeader)
                    MomentumEvidence(snapshot: snapshot)
                    Text(story.definition).font(.jovraBody)
                    ForEach(story.rows) { row in
                        if let set = row.setStart {
                            Text(MatchOverviewLabels.set(index: set)).font(.jovraHeadline).accessibilityAddTraits(.isHeader)
                        }
                        Divider()
                        let summary = String(localized: "\(story.player) won \(row.fraction). Balance \(row.balance).",
                                             table: "Sessions.MatchOverview")
                        if let id = row.pointID {
                            Button { play(id) } label: {
                                HStack {
                                    Text(verbatim: row.point + "\n" + summary)
                                        .font(.jovraBody)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: Space.x1)
                                    Image(systemName: "play.circle").font(.title2).accessibilityHidden(true)
                                }
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint(Text("Open this point in Replay", tableName: "Sessions.MatchOverview"))
                            .accessibilityIdentifier("matchOverview.momentum.row.\(row.id)")
                        } else if let notice = row.notice {
                            Text(verbatim: notice + "\n" + summary)
                                .font(.jovraBody)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .scrollTargetLayout()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Space.screenMargin)
            }
            // Keep the first visible point clear of the fixed Done control after scrolling.
            .scrollTargetBehavior(.viewAligned)
        }
        .padding(.top, Space.x2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.container")
        .presentationSizing(.page)
    }
}

struct MomentumAudioGraph: AXChartDescriptorRepresentable {
    let story: MatchMomentum

    func makeChartDescriptor() -> AXChartDescriptor {
        let title = String(localized: "Point balance", table: "Sessions.MatchOverview")
        let axis = AXCategoricalDataAxisDescriptor(title: String(localized: "Point", table: "Sessions.MatchOverview"),
                                                   categoryOrder: story.rows.map(\.point))
        let limit = Double(story.window)
        let values = AXNumericDataAxisDescriptor(title: title, range: -limit...limit, gridlinePositions: [-limit, 0, limit]) {
            Int($0.rounded()).formatted()
        }
        let points = story.rows.map { AXDataPoint(x: $0.point, y: Double($0.balance), label: $0.fraction) }
        return AXChartDescriptor(title: title, summary: story.definition, xAxis: axis, yAxis: values, additionalAxes: [],
            series: [AXDataSeriesDescriptor(name: story.player, isContinuous: true, dataPoints: points)])
    }
}
