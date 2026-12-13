@preconcurrency import AVFoundation
import JovraCore

/// Imports store an absolute display angle. Players and image generators already honor the
/// track matrix, so only apply the difference, including when the saved angle wraps to zero.
public enum ImportRotation {
    /// Change only the video track. The native player can still lay out timed text upright.
    /// Use the unmodified asset for the common case. A missing matrix must not be guessed.
    public static func presentationAsset(_ source: AVURLAsset, saved: SessionSegmentRotationDegrees?,
                                         removingAudio: Bool = false) async throws -> AVAsset {
        guard saved != nil || removingAudio else { return source }
        do {
            var corrected: CGAffineTransform?
            if let saved {
                guard let track = try await source.loadTracks(withMediaType: .video).first else {
                    throw PlaybackOpenError.noVideo
                }
                let (matrix, size) = try await track.load(.preferredTransform, .naturalSize)
                if delta(matrix, saved) != 0 { corrected = displayTransform(matrix, size: size, saved: saved) }
            }
            guard corrected != nil || removingAudio else { return source }
            try Task.checkCancellation()
            let movie = AVMutableMovie(url: source.url, options: [
                AVMovieReferenceRestrictionsKey: source.referenceRestrictions.rawValue,
            ])
            if removingAudio {
                let tracks = try await movie.loadTracks(withMediaType: .audio)
                guard !tracks.isEmpty else { throw PlaybackOpenError.unreadable }
                for track in tracks { movie.removeTrack(track) }
            }
            if let corrected {
                guard let track = try await movie.loadTracks(withMediaType: .video).first else {
                    throw PlaybackOpenError.noVideo
                }
                track.preferredTransform = corrected
            }
            guard let snapshot = movie.copy() as? AVMovie else { throw PlaybackOpenError.unreadable }
            return snapshot
        } catch {
            try Task.checkCancellation()
            throw PlaybackOpenError.unreadable
        }
    }

    private static func delta(_ track: CGAffineTransform, _ saved: SessionSegmentRotationDegrees) -> Int {
        (saved.rawValue - MediaProbe.rotationDegrees(of: track) + 360) % 360
    }

    static func displayTransform(_ track: CGAffineTransform, size: CGSize,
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
