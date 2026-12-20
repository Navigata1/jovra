import SwiftUI

/// Extension point: cards between the transport and the point list that follow the playhead and can move it.
/// The rally-only card (T33) and the rally timeline (T34). A section adds its own top spacing, so one that is off
/// leaves no gap.
struct ReplaySections: View {
    var context: ReplayContext
    /// Moves the video to a session time in milliseconds.
    var seek: (Int) -> Void
    @Environment(\.capabilityRegistry) private var registry
    @Environment(\.launchConfiguration) private var launch

    var body: some View {
        RallyOnlyCard(session: context.session)
        if RallyTimelineAvailability.isOn(registry: registry, launch: launch) {
            RallySection(context: context, seek: seek).padding(.top, Space.x3)
        }
    }
}
