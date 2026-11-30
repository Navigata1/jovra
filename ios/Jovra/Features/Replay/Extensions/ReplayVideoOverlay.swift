import SwiftUI

/// Extension point: a layer drawn over the video picture, under the scoreboard and badges. Drawing mode and pose
/// overlays add their views here. Empty until a ticket fills it.
struct ReplayVideoOverlay: View {
    var context: ReplayContext

    var body: some View {
        EmptyView()
    }
}
