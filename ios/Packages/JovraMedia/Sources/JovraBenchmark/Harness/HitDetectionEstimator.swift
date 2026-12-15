import Foundation
import JovraMedia

/// The app's own audio hit detection, run on a clip's rendered media. It never looks at the truth.
public struct HitDetectionEstimator: BenchmarkEstimator {
    public enum Failure: Error, Equatable { case notRendered(String), noSound(String) }

    public static let id = HitDetector.capabilityID

    /// The app's own choice unless a test weakens it on purpose.
    let selector: HitSelector

    public init(selector: HitSelector = HitSelector()) { self.selector = selector }

    public var identity: EstimatorIdentity {
        EstimatorIdentity(id: Self.id, methodVersion: HitDetector.version, role: .candidate)
    }

    public func estimate(_ clip: BenchmarkClip) async throws -> [RationalTime] {
        guard let url = clip.mediaURL else { throw Failure.notRendered(clip.truth.id) }
        guard let onsets = try await HitDetector.onsets(in: url) else { throw Failure.noSound(clip.truth.id) }
        return selector.hits(among: onsets).map { RationalTime(value: $0.timeUs, timescale: 1_000_000) }
    }
}
