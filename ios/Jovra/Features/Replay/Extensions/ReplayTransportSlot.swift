import SwiftUI

/// Extension point: the TransportBar's fifth slot (screens.md S10 §5). T33 puts the "Rally only" toggle here (N7),
/// driving Replay's player. Until then it is empty and the transport shows four discs.
struct ReplayTransportSlot: View {
    var context: ReplayContext
    /// Replay's player; nil when the slot is built without one (no disc then).
    var playback: ReplayPlaybackModel? = nil

    var body: some View {
        EmptyView()
    }
}

/// Extension point: what the fifth slot shows under the transport, such as its caption and settings (N7's
/// "Rally only · 18 min of 54" and "Show all footage"). It comes first among `ReplaySections` and adds its own top
/// spacing, so an empty one leaves no gap.
struct ReplayTransportSlotDetail: View {
    var context: ReplayContext

    var body: some View {
        EmptyView()
    }
}
