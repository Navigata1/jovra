import SwiftUI

/// Replay's rally-only card (N7): what rally-only playback is keeping, where its cuts come from, and the way back
/// to all footage one tap away. It shows only while rally-only playback is on, when every clip is left out, or
/// when the session has nothing to cut around yet.
struct RallyOnlyCard: View {
    var session: SessionID
    @State private var model: RallyOnlyModel
    @State private var showsClips = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(session: SessionID) {
        self.session = session
        _model = State(initialValue: RallyOnlyModels.model(for: session))
    }

    var body: some View {
        if model.isOn, let summary = model.summary {
            card { on(summary) }
        } else if model.hasLoaded, let summary = model.summary, !summary.canPlay {
            card { noneSelected }
        } else if model.hasLoaded, model.summary == nil {
            unavailable
        }
    }

    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            content()
            if model.saveFailed {
                Label {
                    Text("Couldn't save that change. Your video and points are unchanged.", tableName: "Replay.RallyOnly")
                } icon: {
                    Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                }
                .font(.subheadline)
                .foregroundStyle(.jovra(.attentionInk))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("rallyOnly.saveFailed")
            }
        }
        .jovraCard()
        .padding(.top, Space.x3)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rallyOnly.card")
        .sheet(isPresented: $showsClips) {
            RallyOnlySheet(model: model)
        }
    }

    @ViewBuilder private func on(_ summary: RallyOnlySummary) -> some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            Text(verbatim: RallyOnlyText.caption(summary.plan))
                .font(.jovraHeadline)
                .foregroundStyle(.jovra(.textPrimary))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(Text(verbatim: captionSpoken(summary)))
                .accessibilityIdentifier("rallyOnly.caption")
            RallyOnlySourceBadge(source: summary.source)
        }
        // Side by side at ordinary sizes; stacked and full width at accessibility sizes, so each label has the
        // whole card to wrap in.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.x1))
            : AnyLayout(HStackLayout(spacing: Space.x1))
        layout { showAll; clips }
    }

    private var noneSelected: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("Every clip is left out of rally-only playback. Choose the points to keep.", tableName: "Replay.RallyOnly")
                .foregroundStyle(.jovra(.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("rallyOnly.noneSelected")
            clips
        }
    }

    private var unavailable: some View {
        Label {
            Text(verbatim: RallyOnlyText.unavailable)
        } icon: {
            Image(systemName: "timeline.selection").accessibilityHidden(true)
        }
        .font(.subheadline)
        .foregroundStyle(.jovra(.textSecondary))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, Space.x3)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("rallyOnly.unavailableNote")
    }

    private var showAll: some View {
        Button(String(localized: "Show all footage", table: "Replay.RallyOnly")) {
            Task { await model.setOn(false) }
        }
        .buttonStyle(JovraButtonStyle(kind: .primary, fullWidth: dynamicTypeSize.isAccessibilitySize, size: .compact))
        .accessibilityIdentifier("rallyOnly.showAll")
    }

    private var clips: some View {
        Button(String(localized: "Clips and timing", table: "Replay.RallyOnly")) { showsClips = true }
            .buttonStyle(JovraButtonStyle(kind: .secondary, fullWidth: dynamicTypeSize.isAccessibilitySize, size: .compact))
            .accessibilityIdentifier("rallyOnly.clips")
    }

    private func captionSpoken(_ summary: RallyOnlySummary) -> String {
        String(localized: "Rally only, \(RallyOnlyText.spokenLength(summary.plan))", table: "Replay.RallyOnly",
               comment: "VoiceOver: the rally-only caption, e.g. Rally only, 22 minutes of 54")
    }
}

/// Where rally-only playback's cuts come from (ADR-0004 provenance): "From your marks" carries the manual symbol,
/// rally finding the estimated one. Drawn here rather than with `ProvenanceBadge`, whose capsule is sized for one
/// word: this caption wraps at the largest text sizes and keeps growing with Dynamic Type in every layout.
struct RallyOnlySourceBadge: View {
    var source: RallyOnlySource

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.half) {
            Image(systemName: source == .marks ? "hand.point.up.left" : "plusminus")
                .accessibilityHidden(true)
            Text(verbatim: RallyOnlyText.source(source))
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.jovra(.textPrimary))
        .padding(.horizontal, Space.x1)
        .padding(.vertical, Space.half)
        .background(Color.jovra(.surfaceSunken), in: RoundedRectangle(cornerRadius: Space.x1, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: RallyOnlyText.source(source)))
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier("rallyOnly.source")
    }
}
