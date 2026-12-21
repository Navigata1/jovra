import SwiftUI

/// Extension point: the TransportBar's fifth slot (screens.md S10 §5). On Replay it holds the "Rally only" toggle
/// (N7, T33), which switches Replay's player between a `RallyComposition` and the full video. Without a player the
/// slot is empty and the transport shows four discs.
struct ReplayTransportSlot: View {
    var context: ReplayContext
    /// Replay's player; nil when the slot is built without one (no disc then).
    var playback: ReplayPlaybackModel? = nil

    var body: some View {
        if let playback {
            RallyOnlyToggle(session: context.session, playback: playback)
        }
    }
}

/// Extension point: what the fifth slot shows under the transport. For Rally only (T33): the caption
/// ("Rally only · 18 min of 54"), the source badge, "Show all footage" and the clips and timing. It comes first
/// among `ReplaySections` and adds its own top spacing, so an empty one leaves no gap.
struct ReplayTransportSlotDetail: View {
    var context: ReplayContext

    var body: some View {
        RallyOnlyCard(session: context.session)
    }
}
