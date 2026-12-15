import Foundation

/// The player's verdicts on one session's hits. They are kept apart from what was heard (ADR-0003), in their own
/// file outside the analysis folder, so listening again never loses them.
struct HitReviewStore: Sendable {
    struct Decision: Codable, Equatable, Sendable {
        var hitMs: Int
        /// Nil takes an earlier verdict back.
        var verdict: HitVerdict?
        /// The method whose hit this was, `model:audio.hitDetection@1.0.0`.
        var source: String
        var at: Date
    }

    private struct Document: Codable {
        var kind = "jovra.hitReview"
        var schemaVersion = "1.0.0"
        var decisions: [Decision] = []
    }

    /// A later method may time the same sound a little differently.
    static let matchMs = 60

    var file: URL

    /// Every decision in the order it was made. Nothing is edited in place.
    func decisions() throws -> [Decision] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try Self.decoder.decode(Document.self, from: Data(contentsOf: file)).decisions
    }

    func append(_ new: [Decision]) throws {
        guard !new.isEmpty else { return }
        let document = Document(decisions: try decisions() + new)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encoder.encode(document).write(to: file, options: .atomic)
    }

    /// The latest verdict for each of `hits`. A decision belongs to the closest hit within `matchMs`.
    static func verdicts(_ decisions: [Decision], for hits: [Int]) -> [Int: HitVerdict] {
        var result: [Int: HitVerdict] = [:]
        for decision in decisions {
            guard let hit = hits.min(by: { abs($0 - decision.hitMs) < abs($1 - decision.hitMs) }),
                  abs(hit - decision.hitMs) <= matchMs else { continue }
            result[hit] = decision.verdict
        }
        return result
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
