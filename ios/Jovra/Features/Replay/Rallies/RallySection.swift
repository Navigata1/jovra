import JovraCore
import JovraVision
import SwiftUI

/// Replay's rally timeline: the rallies heard in the recording, the hits in the one on screen, and the player's
/// decision on each. Every number is an estimate until its rally has been checked.
struct RallySection: View {
    var context: ReplayContext
    var seek: (Int) -> Void
    @Environment(\.localCaptureLibrary) private var library
    @State private var model = RallyTimelineModel()

    private var playheadMs: Int { Int(context.time.value * 1_000 / Int64(context.time.timescale)) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            SectionHeader(title: String(localized: "Rallies", table: "Replay.Rallies")) {
                if context.isSample { SampleBadge(size: .small) }
            }
            content
        }
        .jovraCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rallies.section")
        .task(id: context.session) {
            guard case .ready(let library) = library else { return }
            await model.open(library: library, session: context.session)
        }
        .onChange(of: playheadMs) { _, ms in model.follow(ms) }
        .onDisappear { model.close() }
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, minHeight: HitTarget.minimum)
        case .ready:
            note(String(localized: "Find each hit by its sound. Your video stays on this device.", table: "Replay.Rallies"),
                 identifier: "rallies.ready")
            action(String(localized: "Find rallies", table: "Replay.Rallies"), kind: .primary, identifier: "rallies.find") { model.listen() }
        case .listening(let progress):
            ProgressView(value: min(1, max(0, progress))) {
                Text("Finding hits · \(JovraFormat.percent(Int(progress * 100)))", tableName: "Replay.Rallies")
                    .font(.subheadline).monospacedDigit()
            }
            .tint(.jovra(.accentInk))
            .accessibilityIdentifier("rallies.progress")
            if let hold = model.hold { note(RallyText.hold(hold), identifier: "rallies.hold") }
            action(String(localized: "Stop", table: "Replay.Rallies"), kind: .secondary, identifier: "rallies.stop") { model.stopListening() }
        case .noSound:
            note(String(localized: "This session was recorded without audio, so its hits can't be found.", table: "Replay.Rallies"),
                 identifier: "rallies.noSound")
        case .failed:
            note(String(localized: "Couldn't find the hits. Your video and points are unchanged.", table: "Replay.Rallies"),
                 identifier: "rallies.failed")
            action(String(localized: "Try again", table: "Replay.Rallies"), kind: .secondary, identifier: "rallies.retry") { model.listen() }
        case .found(let timeline) where timeline.rallies.isEmpty:
            note(String(localized: "No rallies found. The hits may be too quiet, or other sounds too loud.", table: "Replay.Rallies"),
                 identifier: "rallies.none")
        case .found(let timeline):
            RallyOverview(timeline: timeline, selected: model.selectedRally, onSelect: show).equatable()
            if let rally = model.selectedRally { detail(rally, in: timeline) }
        }
    }

    // MARK: The rally on screen

    private func detail(_ rally: RallyTimeline.Rally, in timeline: RallyTimeline) -> some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            stepper(rally, in: timeline)
            VStack(alignment: .leading, spacing: Space.x1) {
                ProvenanceBadge(kind: .provenance(rally.provenance), size: .small)
                    .accessibilityIdentifier("rallies.provenance")
                Text(verbatim: RallyText.summary(rally))
                    .font(.headline).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("rallies.summary")
            }
            HitStrip(rally: rally, selectedHitID: model.selectedHitID) { hit in
                model.select(hit)
                seek(hit.tMs)
            }
            decisions(rally)
        }
    }

    private func stepper(_ rally: RallyTimeline.Rally, in timeline: RallyTimeline) -> some View {
        let number = (timeline.rallies.firstIndex { $0.id == rally.id } ?? 0) + 1
        return HStack(spacing: Space.x1) {
            step("chevron.left", label: String(localized: "Previous rally", table: "Replay.Rallies"), to: model.rally(offset: -1),
                 identifier: "rallies.previous")
            Text("Rally \(JovraFormat.count(number)) of \(JovraFormat.count(timeline.rallies.count))", tableName: "Replay.Rallies")
                .font(.subheadline.weight(.semibold)).monospacedDigit()
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("rallies.position")
            step("chevron.right", label: String(localized: "Next rally", table: "Replay.Rallies"), to: model.rally(offset: 1),
                 identifier: "rallies.next")
        }
    }

    private func step(_ symbol: String, label: String, to rally: RallyTimeline.Rally?, identifier: String) -> some View {
        Button { if let rally { show(rally) } } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(.jovra(rally == nil ? .textSecondary : .textPrimary))
                .opacity(rally == nil ? 0.4 : 1)
                .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                .background(Color.jovra(.surfaceSunken), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(rally == nil)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder private func decisions(_ rally: RallyTimeline.Rally) -> some View {
        ChipFlowLayout(spacing: Space.x1) {
            if let hit = model.selectedHit {
                if hit.verdict == .rejected {
                    action(String(localized: "Put back", table: "Replay.Rallies"), kind: .secondary, identifier: "rallies.putBack") {
                        Task { await model.decide(nil, for: [hit]) }
                    }
                } else {
                    action(String(localized: "Not a hit", table: "Replay.Rallies"), kind: .secondary, identifier: "rallies.reject") {
                        Task { await model.decide(.rejected, for: [hit]) }
                    }
                }
            }
            if !rally.isReviewed {
                action(String(localized: "Confirm rally", table: "Replay.Rallies"), kind: .primary, identifier: "rallies.confirm") {
                    Task { await model.confirm(rally) }
                }
            }
        }
        if model.saveFailed {
            note(String(localized: "Couldn't save that. Try again.", table: "Replay.Rallies"), identifier: "rallies.saveFailed")
        }
    }

    /// A rally opens a little early, so its first swing is on screen.
    private static let leadInMs = 1_000

    private func show(_ rally: RallyTimeline.Rally) {
        model.select(rally)
        seek(max(0, rally.startMs - Self.leadInMs))
    }

    // MARK: Pieces

    private func note(_ text: String, identifier: String) -> some View {
        Text(verbatim: text)
            .foregroundStyle(.jovra(.textSecondary))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(identifier)
    }

    private func action(_ title: String, kind: JovraButtonStyle.Kind, identifier: String, run: @escaping () -> Void) -> some View {
        Button(title, action: run)
            .buttonStyle(JovraButtonStyle(kind: kind, size: .compact))
            .accessibilityIdentifier(identifier)
    }
}

/// The sentences the rally timeline shows and speaks.
enum RallyText {
    /// "7 hits · 8.4s · 1.4s between hits". A rally with one counted hit has no length to show.
    static func summary(_ rally: RallyTimeline.Rally) -> String {
        let hits = String(localized: "\(rally.counted.count) hits", table: "Replay.Rallies")
        guard let length = rally.lengthMs, let between = rally.betweenHitsMs else { return hits }
        return String(localized: "\(hits) · \(JovraFormat.seconds(ms: length)) · \(JovraFormat.seconds(ms: between)) between hits",
                      table: "Replay.Rallies")
    }

    static func hold(_ pause: AnalysisPause) -> String {
        switch pause {
        case .criticalHeat: String(localized: "Waiting for your iPhone to cool down", table: "Replay.Rallies")
        case .lowBattery: String(localized: "Low battery. Plug in to continue.", table: "Replay.Rallies")
        }
    }

    static func verdict(_ hit: RallyTimeline.Hit) -> String {
        switch hit.verdict {
        case .confirmed: String(localized: "Confirmed", table: "Replay.Rallies")
        case .rejected: String(localized: "Not a hit", table: "Replay.Rallies")
        case nil: String(localized: "Not checked", table: "Replay.Rallies")
        }
    }
}
