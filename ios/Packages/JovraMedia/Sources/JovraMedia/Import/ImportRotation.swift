import AVFoundation
import JovraCore

/// Imports store an absolute display angle. Players and image generators already honor the
/// track matrix, so only apply the difference, including when the saved angle wraps to zero.
public enum ImportRotation {
    public static func additionalDegrees(url: URL, saved: SessionSegmentRotationDegrees?) async throws -> Int {
        guard let saved, let track = try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first else { return 0 }
        return delta(try await track.load(.preferredTransform), saved)
    }

    private static func delta(_ track: CGAffineTransform, _ saved: SessionSegmentRotationDegrees) -> Int {
        (saved.rawValue - MediaProbe.rotationDegrees(of: track) + 360) % 360
    }

    static func exportTransform(_ track: CGAffineTransform, size: CGSize,
                                saved: SessionSegmentRotationDegrees) -> CGAffineTransform {
        // Exact coefficients keep the transformed bounds integral. Preserve any reflection.
        let turn: CGAffineTransform
        switch delta(track, saved) {
        case 90: turn = .init(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0)
        case 180: turn = .init(a: -1, b: 0, c: 0, d: -1, tx: 0, ty: 0)
        case 270: turn = .init(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 0)
        default: return track
        }
        let rotated = track.concatenating(turn)
        let bounds = CGRect(origin: .zero, size: size).applying(rotated)
        return rotated.concatenating(.init(translationX: -bounds.minX, y: -bounds.minY))
    }
}
