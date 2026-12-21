import SwiftUI
import UIKit

/// The capture route's camera-access state (W2-06): replaces "Preparing your recording" when the camera is
/// not allowed. It says why JOVRA can't record and offers the one thing that fixes it (JOVRA's explanation
/// or iOS Settings) and the thing that works without the camera (Import a video). Nothing imitates Apple's
/// prompt; iOS Settings is the system's own screen.
struct CaptureCameraAccessCard: View {
    var block: CaptureCameraBlock
    var allowCamera: () -> Void
    var importVideo: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        // With nothing to change in iOS Settings (restricted), importing is the main way forward.
        let importAction = StateCard.Action(title: String(localized: "Import a video", table: "Capture"),
                                            identifier: "capture.cameraAccess.import", perform: importVideo)
        StateCard(symbol: block.symbol, title: block.title, message: block.message,
                  primaryAction: primary ?? importAction,
                  secondaryAction: primary == nil ? nil : importAction)
            .accessibilityIdentifier("capture.cameraAccess")
    }

    private var primary: StateCard.Action? {
        switch block.primary {
        case .allowCamera?:
            .init(title: String(localized: "Allow camera", table: "Capture"), identifier: "capture.cameraAccess.allow",
                  perform: allowCamera)
        case .openSettings?:
            .init(title: String(localized: "Open iOS Settings", table: "Capture"), identifier: "capture.cameraAccess.openSettings") {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                openURL(url)
            }
        case nil:
            nil
        }
    }
}
