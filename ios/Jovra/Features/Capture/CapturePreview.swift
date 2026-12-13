import AVFoundation
import SwiftUI

/// A single capture owns its preview across the framing and recording surfaces.
@MainActor
final class CapturePreviewConnection {
    private var current: AVCaptureVideoPreviewLayer?

    func preview(for session: AVCaptureSession) -> AVCaptureVideoPreviewLayer {
        // Attaching a second connection during Record can stall camera delivery.
        // A reset can replace the session, in which case the old connection is obsolete.
        if let current, current.session === session { return current }
        current?.removeFromSuperlayer()
        current?.session = nil
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspect
        current = layer
        return layer
    }
}

/// Actual camera framing; the caller labels the synthetic preview separately from its recorder.
/// Letterboxing preserves the video frame, and the player is never another capture pipeline.
struct CapturePreview: UIViewRepresentable {
    let connection: CapturePreviewConnection
    var session: AVCaptureSession?
    var fixture: URL?
    func makeUIView(context: Context) -> CapturePreviewSurface {
        let surface = CapturePreviewSurface()
        if let session {
            surface.videoLayer = connection.preview(for: session)
        } else if let fixture {
            let player = AVQueuePlayer(); player.isMuted = true
            surface.player = player
            surface.loop = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: fixture))
            let layer = AVPlayerLayer(player: player); layer.videoGravity = .resizeAspect
            surface.videoLayer = layer; player.play()
        }
        if let layer = surface.videoLayer {
            layer.removeFromSuperlayer()
            surface.layer.addSublayer(layer)
        }
        return surface
    }
    func updateUIView(_ surface: CapturePreviewSurface, context: Context) {
        guard let session, let layer = surface.videoLayer as? AVCaptureVideoPreviewLayer,
              layer.superlayer === surface.layer, layer.session !== session else { return }
        layer.removeFromSuperlayer()
        let next = connection.preview(for: session)
        surface.videoLayer = next
        surface.layer.addSublayer(next)
        surface.setNeedsLayout()
    }
    static func dismantleUIView(_ surface: CapturePreviewSurface, coordinator: ()) { surface.player?.pause() }
}

final class CapturePreviewSurface: UIView {
    var videoLayer: CALayer?
    var player: AVQueuePlayer?
    var loop: AVPlayerLooper?
    override func layoutSubviews() {
        super.layoutSubviews()
        // The old SwiftUI surface may still lay out during the transition.
        if videoLayer?.superlayer === layer { videoLayer?.frame = bounds }
    }
}
