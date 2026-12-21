import JovraCore
import SwiftUI

/// The saved match's first read-only overview slice (S09). Format edits and deeper charts are separate.
struct MatchOverviewScreen: View {
    var session: SessionID
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppRouter.self) private var router
    @Environment(\.localCaptureLibrary) private var library
    @State private var snapshot: MatchOverviewSnapshot?
    @State private var failed = false
    @State private var showsBreakdown = false
    @State private var showsEndings = false
    @State private var showsServers = false
    @State private var showsRallies = false
    private struct LoadKey: Hashable { var session: SessionID; var cover: FullScreenRoute? }

    var body: some View {
        JovraScreen(title: String(localized: "Match overview", table: "Sessions.MatchOverview")) {
            Button { dismiss() } label: {
                Label(String(localized: "Back to sessions", table: "Sessions.MatchOverview"), systemImage: "chevron.left")
            }
            .buttonStyle(.jovraCompact)
            .accessibilityIdentifier("matchOverview.back")
        } content: {
            if let snapshot { overview(snapshot) }
            else if failed {
                StateCard(symbol: "exclamationmark.triangle",
                          title: String(localized: "Match could not be loaded", table: "Sessions.MatchOverview"),
                          message: String(localized: "Your session has not been changed. Return to your sessions and try again.", table: "Sessions.MatchOverview"))
                .accessibilityIdentifier("matchOverview.unavailable")
            } else {
                ProgressView(String(localized: "Loading saved match…", table: "Sessions.MatchOverview"))
            }
        }
        .task(id: LoadKey(session: session, cover: router.fullScreenRoute)) {
            // Replay/review may correct the log. Read the saved document again when the cover closes.
            guard router.fullScreenRoute == nil else { return }
            await load()
        }
    }

    private func load() async {
        snapshot = nil
        failed = false
        guard case .ready(let library) = library else { failed = true; return }
        do {
            let document = try await library.load(session)
            let work = Task.detached(priority: .userInitiated) {
                let media = document.sample == nil ? nil : ReplayPlaybackModel.bundledSampleMedia()
                return try MatchOverviewSnapshot(document: document, sampleMedia: media)
            }
            let loaded = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            try Task.checkCancellation()
            snapshot = loaded
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
        }
    }

    /// Wide landscape phones can report regular width but still need a single column.
    static func pairsMetrics(width: UserInterfaceSizeClass?, height: UserInterfaceSizeClass?,
                             text: DynamicTypeSize) -> Bool {
        width == .regular && height == .regular && !text.isAccessibilitySize
    }

    private func overview(_ data: MatchOverviewSnapshot) -> some View {
        let paired = Self.pairsMetrics(width: widthClass, height: heightClass, text: typeSize)
        let columns = paired ? AnyLayout(HStackLayout(alignment: .top, spacing: Space.x3))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: Space.x3))
        return columns {
            summary(data, paired: paired)
            statistics(data, paired: paired)
        }
    }

    private func summary(_ data: MatchOverviewSnapshot, paired: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            header(data)
            if !paired { statisticsHeading(data) }
            let pair = paired
                ? AnyLayout(HStackLayout(alignment: .top, spacing: Space.x2))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: Space.x3))
            pair {
                MatchOverviewMetric(identifier: "points", label: localized("Points"), stat: data.points,
                                    definition: localized("Scoring points with a known winner, excluding points after the match ended."))
                MatchOverviewMetric(identifier: "pointsWon",
                                    label: MatchOverviewLabels.headline(localized("Points won"), for: data, paired: paired),
                                    stat: data.stat("totalPointsWon", side: data.focus),
                                    definition: localized("Points won by this side out of all scoring points with a known winner."))
            }
            pair {
                MatchOverviewMetric(identifier: "firstServes",
                                    label: MatchOverviewLabels.headline(localized("First serves"), for: data, paired: paired),
                                    stat: data.stat("firstServeIn", side: data.focus),
                                    definition: localized("First serves in out of service points with known serve results."))
                MatchOverviewMetric(identifier: "shots", label: localized("Shots"), stat: data.stat("shots.total"),
                                    definition: localized("Racket contacts in live play. Only points with a recorded stroke count contribute."))
            }
            story(data)
            Button(String(localized: "Watch match", table: "Sessions.MatchOverview")) {
                router.present(.replay(.init(session: session, point: nil, filter: .all)))
            }
            .buttonStyle(JovraButtonStyle(kind: .primary, fullWidth: true))
            .accessibilityIdentifier("matchOverview.watch")
            // Point review is a placeholder until T30; a Release build leaves the button out until then (W1-03).
            if data.flaggedCount > 0, router.allows(.fullScreen(.pointReview(session, .needsReview))) {
                Button(String(localized: "Review \(JovraFormat.count(data.flaggedCount)) flagged points", table: "Sessions.MatchOverview")) {
                    router.present(.pointReview(session, .needsReview))
                }
                .buttonStyle(JovraButtonStyle(kind: .secondary, fullWidth: true))
                .accessibilityIdentifier("matchOverview.review")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func story(_ data: MatchOverviewSnapshot) -> some View {
        if !data.momentum.series.isEmpty {
            MatchMomentumCard(snapshot: data) { id in
                router.present(.replay(.init(session: session, point: id, filter: .all)))
            }
        }
    }

    private func statisticsHeading(_ data: MatchOverviewSnapshot) -> some View {
        Text(String(localized: "Statistics for \(data.sideNames[data.focus] ?? "")", table: "Sessions.MatchOverview"))
            .font(.jovraHeadline).accessibilityAddTraits(.isHeader)
    }

    private func statistics(_ data: MatchOverviewSnapshot, paired: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            if paired { statisticsHeading(data) }
            MatchOverviewMetric(identifier: "firstServePointsWon", label: localized("First-serve points won"), stat: data.stat("firstServePointsWon", side: data.focus),
                                definition: localized("Points won by this side when its first serve was in, out of all such service points."))
            MatchOverviewMetric(identifier: "reviewCompletion", label: localized("Review completion"), stat: data.stat("review.completion"),
                                definition: localized("Reviewed points out of all played points before the match ended."))
            toggle($showsBreakdown, id: "breakdown", show: "Show serve and return statistics", hide: "Hide serve and return statistics")
            if showsBreakdown { breakdown(data) }
            if !data.doublesServers.isEmpty {
                toggle($showsServers, id: "servers", show: "Show serve statistics by player", hide: "Hide serve statistics by player")
                if showsServers { MatchOverviewServerStats(snapshot: data) }
            }
            toggle($showsEndings, id: "endings", show: "Show point endings", hide: "Hide point endings")
            if showsEndings { endings(data) }
            toggle($showsRallies, id: "rallies", show: "Show rally lengths", hide: "Hide rally lengths")
            if showsRallies { rallies(data) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toggle(_ expanded: Binding<Bool>, id: String,
                        show: String.LocalizationValue, hide: String.LocalizationValue) -> some View {
        Button { expanded.wrappedValue.toggle() } label: {
            HStack(spacing: Space.x2) {
                Text(localized(expanded.wrappedValue ? hide : show))
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: expanded.wrappedValue ? "chevron.up" : "chevron.down")
                    .accessibilityHidden(true)
            }
            .foregroundStyle(.jovra(.textPrimary))
            .frame(minHeight: HitTarget.minimum)
            .padding(.horizontal, Space.x2)
            .padding(.vertical, Space.half)
            .background(Color.jovra(.surface), in: RoundedRectangle(cornerRadius: Radius.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("matchOverview.\(id)")
    }

    @ViewBuilder
    private func endings(_ data: MatchOverviewSnapshot) -> some View {
        sideMetric(data, "aces", "Aces", "Service points recorded as aces for this side.")
        sideMetric(data, "doubleFaults", "Double faults", "Service points recorded as double faults for this side.")
        sideMetric(data, "serviceWinners", "Service winners", "Service points recorded as service winners for this side.")
        sideMetric(data, "winners", "Winners", "Points this side won with a recorded winner, excluding aces and service winners.")
        sideMetric(data, "forcedErrors", "Forced errors", "Points this side lost with a recorded forced error.")
        sideMetric(data, "unforcedErrors", "Unforced errors", "Points this side lost with a recorded unforced error.")
    }

    @ViewBuilder
    private func rallies(_ data: MatchOverviewSnapshot) -> some View {
        Text(localized("Rally lengths for both sides")).font(.jovraHeadline).accessibilityAddTraits(.isHeader)
        Text(localized("Rally length counts the serve and excludes the final error.")).font(.jovraBody)
        MatchOverviewMetric(identifier: "rallyLength.0-4", label: localized("0–4 strokes"),
                            stat: data.stat("rallyLength.0-4"), definition: localized("Played points with a recorded rally length of zero to four strokes."))
        MatchOverviewMetric(identifier: "rallyLength.5-8", label: localized("5–8 strokes"),
                            stat: data.stat("rallyLength.5-8"), definition: localized("Played points with a recorded rally length of five to eight strokes."))
        MatchOverviewMetric(identifier: "rallyLength.9+", label: localized("9 or more strokes"),
                            stat: data.stat("rallyLength.9+"), definition: localized("Played points with a recorded rally length of at least nine strokes."))
        MatchOverviewMetric(identifier: "rallyLength.unknown", label: localized("Unknown rally length"),
                            stat: data.stat("rallyLength.unknown"), definition: localized("Played points without a recorded rally length."))
    }

    @ViewBuilder
    private func breakdown(_ data: MatchOverviewSnapshot) -> some View {
        sideMetric(data, "servicePointsWon", "Service points won", "Points won while serving out of all service points played.")
        sideMetric(data, "secondServePointsWon", "Points won after a 1st-serve fault", "Points won after a first-serve fault. The denominator includes double faults.")
        sideMetric(data, "returnPointsWon", "Return points won", "Points won while returning out of all return points played.")
        sideMetric(data, "breakPointsSaved", "Break points saved", "Break points won while serving out of all break points faced.")
        sideMetric(data, "breakPointsConverted", "Break points converted", "Break points won while returning out of all break point opportunities.")
    }

    private func sideMetric(_ data: MatchOverviewSnapshot, _ key: String, _ label: String.LocalizationValue,
                            _ definition: String.LocalizationValue) -> some View {
        MatchOverviewMetric(identifier: key, label: localized(label), stat: data.stat(key, side: data.focus),
                            definition: localized(definition))
    }

    private func header(_ data: MatchOverviewSnapshot) -> some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text(verbatim: data.title).font(.jovraHeadline).accessibilityAddTraits(.isHeader)
            if data.isSample { SampleBadge(size: .small) }
            if let date = data.createdAt { Text(verbatim: JovraFormat.date(date)).font(.jovraLabel) }
            Text(data.match.doubles ? localized("Doubles") : localized("Singles")).font(.jovraLabel)
            if data.kind == .practiceSet { Text(localized("Scored practice set")).font(.jovraLabel) }
            if data.kind == .tiebreakOnly { Text(localized("Tie-break only")).font(.jovraLabel) }
            Text(result(data)).font(.jovraHeadline).accessibilityIdentifier("matchOverview.result")
            ForEach(Side.allCases, id: \.self) { side in
                VStack(alignment: .leading, spacing: Space.half) {
                    Text(verbatim: data.sideNames[side] ?? "").font(.jovraHeadline)
                    if data.winner == side { Text(localized("WIN")).font(.jovraLabel) }
                    ForEach(data.sets, id: \.index) { set in
                        let games = side == .a ? set.games.A : set.games.B
                        Text(String(localized: "\(MatchOverviewLabels.set(index: set.index)): \(JovraFormat.count(games))", table: "Sessions.MatchOverview"))
                        if let tie = set.tiebreak.value {
                            Text(String(localized: "Tie-break: \(JovraFormat.count(side == .a ? tie.A : tie.B))", table: "Sessions.MatchOverview"))
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("matchOverview.side.\(side.rawValue)")
            }
            if let score = data.match.scoreline.value { Text(verbatim: score).font(.jovraScore) }
            Text(String(localized: "Match duration: \(duration(data.matchDurationMs))", table: "Sessions.MatchOverview"))
            Text(String(localized: "Video length: \(duration(data.videoDurationMs))", table: "Sessions.MatchOverview"))
        }
        .fixedSize(horizontal: false, vertical: true)
        .jovraCard()
    }

    private func result(_ data: MatchOverviewSnapshot) -> String {
        let status = switch data.match.status {
        case .notStarted: localized("Not started")
        case .inProgress: localized("Incomplete match")
        case .completed: localized("Completed match")
        case .retired: localized("Retirement")
        case .defaulted: localized("Default")
        case .walkover: localized("Walkover")
        }
        return data.winner == nil ? String(localized: "\(status). No winner.", table: "Sessions.MatchOverview") : status
    }

    private func duration(_ ms: Int?) -> String {
        ms.map { JovraFormat.clock(seconds: Double($0) / 1000) } ?? "—"
    }
    private func localized(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "Sessions.MatchOverview")
    }
}
