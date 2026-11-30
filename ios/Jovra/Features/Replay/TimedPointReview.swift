import JovraCore
import SwiftUI

/// Precise range entry and observed statistics, available alongside playhead-based point marking.
struct TimedPointReview: View {
    var review: ReviewedPointModel
    var onSelect: (String) -> Void
    var onCorrect: (Side) -> Void
    var onExport: () -> Void
    @State private var expanded = false
    @State private var startText = JovraFormat.count(0)
    @State private var endText = JovraFormat.count(500)
    @State private var formError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            Button {
                expanded.toggle()
            } label: {
                Label { Text("Review the point", tableName: "Replay") } icon: {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                }
            }
            .buttonStyle(.jovraSecondary)
            .accessibilityIdentifier("review.details")
            if expanded { decisions }
        }
    }

    private var decisions: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("Enter the point's start and end in session milliseconds, then choose the winner. Other measurements stay unknown.", tableName: "Replay")
                .fixedSize(horizontal: false, vertical: true)
            field(String(localized: "Point start (ms)", table: "Replay"), text: $startText, id: "review.startMs")
            field(String(localized: "Point end (ms)", table: "Replay"), text: $endText, id: "review.endMs")
            forSides(prefix: "review.add", correct: false)
            if let formError { Text(formError).accessibilityIdentifier("review.rangeError") }
            ForEach(Array(review.points.enumerated()), id: \.element.id) { offset, point in
                let winner = point.winner.value?.rawValue == "A" ? name(.a) : (point.winner.value == nil ? "—" : name(.b))
                Button(String(localized: "Point \(JovraFormat.count(offset + 1)) · \(winner)", table: "Replay")) { onSelect(point.id) }
                    .buttonStyle(.jovraSecondary).accessibilityIdentifier("review.point.\(offset + 1)")
                    .accessibilityValue(review.selectedID == point.id ? String(localized: "Selected", table: "Replay") : "")
            }
            if let selected = review.selected {
                Text("Score before selected point", tableName: "Replay").font(.jovraHeadline)
                Text(review.scoreBefore).font(.jovraMetric).accessibilityIdentifier("review.scoreBefore")
                if review.document?.sample != nil { SampleBadge().accessibilityIdentifier("review.score.sample") }
                let server = review.document?.players.first { $0.id == selected.server.value }?.displayName ?? "—"
                Text("Server: \(server) · Server's score first", tableName: "Replay").fixedSize(horizontal: false, vertical: true)
                ProvenanceBadge(kind: .provenance(selected.provenance))
                forSides(prefix: "review.correct", correct: true)
            }
            Text("Points won by \(name(.a)): \(review.pointsWonAFraction)", tableName: "Replay")
                .font(.jovraHeadline).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("review.pointsWon.A")
            if review.pointsWonA?.evidence.sample == true { SampleBadge().accessibilityIdentifier("review.pointsWon.sample") }
            if let provenance = review.pointsWonA?.evidence.provenance { ProvenanceBadge(kind: .provenance(provenance)) }
            stat(String(localized: "First serves in by \(name(.a))", table: "Replay"), value: review.firstServeInA, id: "review.firstServes.A")
            stat(String(localized: "Shots", table: "Replay"), value: review.shots, id: "review.shots")
            Button(String(localized: "Export clip and data", table: "Replay")) {
                onExport()
            }.buttonStyle(.jovraAccent).accessibilityIdentifier("replay.export")
        }
        .disabled(review.isWorking).jovraCard()
    }

    private func forSides(prefix: String, correct: Bool) -> some View {
        VStack(spacing: Space.x1) {
            ForEach([Side.a, .b], id: \.rawValue) { side in
                Button(correct ? String(localized: "Correct winner to \(name(side))", table: "Replay")
                       : String(localized: "Add point won by \(name(side))", table: "Replay")) {
                    formError = nil
                    if correct { onCorrect(side) }
                    else if let start = milliseconds(startText), let end = milliseconds(endText) {
                        Task { await review.append(winner: side, startMs: start, endMs: end) }
                    } else { formError = String(localized: "Enter whole milliseconds inside your recording.", table: "Replay") }
                }.buttonStyle(.jovraSecondary).accessibilityIdentifier(prefix + "." + side.rawValue)
            }
        }
    }

    private func field(_ title: String, text: Binding<String>, id: String) -> some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            Text(title).font(.jovraLabel).fixedSize(horizontal: false, vertical: true)
            JovraTextInput(text: text, title: title, identifier: id, keyboardType: .numbersAndPunctuation)
                .padding(.horizontal, Space.x2).frame(minHeight: 64)
                .background(Color.jovra(.surfaceSunken), in: RoundedRectangle(cornerRadius: Radius.control))
        }
    }
    private func name(_ side: Side) -> String {
        let id = side == .a ? review.document?.sides?.A.first : review.document?.sides?.B.first
        return review.document?.players.first { $0.id == id }?.displayName
            ?? (side == .a ? String(localized: "Player A", table: "Replay") : String(localized: "Player B", table: "Replay"))
    }
    private func stat(_ title: String, value: DerivedStat?, id: String) -> some View {
        let number: String
        switch value?.value {
        case .count(let count): number = JovraFormat.count(count)
        case .ratio(let ratio): number = JovraFormat.count(ratio.n) + "/" + JovraFormat.count(ratio.d)
        case nil: number = "—"
        }
        return VStack(alignment: .leading, spacing: Space.x1) {
            Text("\(title): \(number)", tableName: "Replay").fixedSize(horizontal: false, vertical: true).accessibilityIdentifier(id)
            if value?.evidence.sample == true { SampleBadge().accessibilityIdentifier(id + ".sample") }
            if let provenance = value?.evidence.provenance { ProvenanceBadge(kind: .provenance(provenance)) }
        }
    }
    private func milliseconds(_ text: String) -> Int? {
        let formatter = NumberFormatter(); formatter.locale = .autoupdatingCurrent
        let normalized = text.replacingOccurrences(of: formatter.groupingSeparator ?? ",", with: "")
        let digits = normalized.compactMap(\.wholeNumberValue)
        guard !digits.isEmpty, digits.count == normalized.count else { return nil }
        return Int(digits.map(String.init).joined())
    }
}
