import SwiftUI

/// The transport's fifth disc on Replay (screens.md S10 §5, N7): Rally only. On, the player plays a
/// `RallyComposition` of each point with its pre-roll and post-roll; off, it plays all footage. A session with
/// nothing to cut around, or a video that cannot play a cut, shows the disc dimmed, and tapping it says why.
struct RallyOnlyToggle: View {
    var session: SessionID
    var playback: ReplayPlaybackModel
    @Environment(\.localCaptureLibrary) private var library
    @State private var model: RallyOnlyModel
    @State private var explainsUnavailable = false

    init(session: SessionID, playback: ReplayPlaybackModel) {
        self.session = session
        self.playback = playback
        _model = State(initialValue: RallyOnlyModels.model(for: session))
    }

    private var title: String { String(localized: "Rally only", table: "Replay.RallyOnly") }

    var body: some View {
        Button(action: tap) {
            Image(systemName: "timeline.selection")
                .font(.title3.weight(.semibold))
                .opacity(canTurnOn || !model.hasLoaded ? 1 : 0.4)
                .transportDisc(.secondary, isSelected: model.isOn)
        }
        .buttonStyle(TransportPressStyle())
        .disabled(!model.hasLoaded)
        .popover(isPresented: $explainsUnavailable) {
            Text(verbatim: unavailableReason)
                .font(.subheadline)
                .foregroundStyle(.jovra(.textPrimary))
                .fixedSize(horizontal: false, vertical: true)
                .padding(Space.x2)
                .frame(maxWidth: 280)
                .presentationCompactAdaptation(.popover)
                .accessibilityIdentifier("rallyOnly.unavailable")
        }
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(Text(verbatim: spokenValue))
        .accessibilityHint(canTurnOn ? Text(verbatim: "") : Text(verbatim: unavailableReason))
        .accessibilityAddTraits(.isToggle)
        .accessibilityShowsLargeContentViewer { Label(title, systemImage: "timeline.selection") }
        .accessibilityIdentifier("transport.rallyOnly")
        .task(id: ObjectIdentifier(playback)) {
            model.attach(playback)
            guard case .ready(let library) = library else { return }
            await model.open(documents: library)
        }
    }

    private var spokenValue: String {
        if model.isOn, let plan = model.plan {
            let length = RallyOnlyText.spokenLength(plan)
            return String(localized: "On, \(length)", table: "Replay.RallyOnly",
                          comment: "VoiceOver: the Rally only toggle when on, e.g. On, 22 minutes of 54")
        }
        if model.hasLoaded, !canTurnOn { return String(localized: "Unavailable", table: "Replay.RallyOnly") }
        return String(localized: "Off", table: "Replay.RallyOnly")
    }

    private var canTurnOn: Bool { model.isAvailable && model.playsCuts }

    private var unavailableReason: String {
        model.playsCuts ? RallyOnlyText.unavailable : RallyOnlyText.unsteadyVideo
    }

    private func tap() {
        guard canTurnOn || model.isOn else {
            explainsUnavailable = true
            return
        }
        Task { await model.setOn(!model.isOn) }
    }
}
