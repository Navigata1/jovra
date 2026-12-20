import SwiftUI

/// Extension point: the TransportBar's fifth slot (screens.md S10 §5). On Replay it holds the "Rally only" toggle
/// (N7, T33), which drives Replay's player. Without a player the slot is empty and the transport shows four discs.
struct ReplayTransportSlot: View {
    var context: ReplayContext
    var playback: ReplayPlaybackModel? = nil

    var body: some View {
        if let playback {
            RallyOnlyToggle(session: context.session, playback: playback)
        }
    }
}
