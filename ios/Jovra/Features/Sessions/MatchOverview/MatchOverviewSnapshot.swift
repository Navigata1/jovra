import Foundation
import JovraCore

/// A read-only projection of one saved match. No original video, cache or analysis is read.
struct MatchOverviewSnapshot: Sendable {
    enum LoadError: Error { case notAMatch }
    let title: String
    let createdAt: Date?
    let kind: SessionDocumentSessionKind
    let isSample: Bool
    let sideNames: [Side: String]
    let focus: Side
    let match: TimelineMatchSummary
    let sets: [TimelineSetRecord]
    let matchDurationMs: Int?
    let videoDurationMs: Int?
    let points: DerivedStat
    let momentum: StatsResultMomentum
    let setStarts: [Int: Int]
    struct StoryPoint: Sendable {
        let number: Int
        let penalty: Bool
        let replayID: String?
    }
    let storyPoints: [StoryPoint]
    struct DoublesServer: Sendable {
        let id: String
        let displayName: String
    }
    let doublesServers: [DoublesServer]
    private let lines: [StatLine]

    init(document: SessionDocument, sampleMedia: SampleMediaCatalog? = nil) throws {
        try Task.checkCancellation()
        guard document.match != nil else { throw LoadError.notAMatch }
        let timeline = try ScoringEngine.fold(ScoringInput(session: document))
        title = document.title
        let fractionalDate = ISO8601DateFormatter()
        fractionalDate.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        createdAt = fractionalDate.date(from: document.createdAt) ?? ISO8601DateFormatter().date(from: document.createdAt)
        kind = document.sessionKind
        isSample = document.sample != nil
        func players(_ ids: [String]) -> [SessionPlayer] {
            ids.compactMap { id in document.players.first { $0.id == id } }
        }
        let sideA = players(document.sides?.A ?? [])
        let sideB = players(document.sides?.B ?? [])
        sideNames = [.a: sideA.map(\.displayName).joined(separator: " / "),
                     .b: sideB.map(\.displayName).joined(separator: " / ")]
        doublesServers = timeline.match.doubles ? Self.serverOptions(sideA: sideA, sideB: sideB) : []
        let selfID = document.players.first(where: \.isSelf)?.id
        focus = selfID.map { document.sides?.B.contains($0) == true } == true ? .b : .a
        match = timeline.match
        sets = timeline.sets
        let stats = try StatsEngine.compute(timeline)
        matchDurationMs = stats.durationMs.value
        momentum = stats.momentum
        videoDurationMs = document.recording.durationMs
        points = try StatsEngine.stat(.points, in: timeline, sample: isSample)
        // Use the engine’s contributor order so gaps and post-match events never shift the chart.
        let setsByID = timeline.points.reduce(into: [String: Int]()) { $0[$1.id] = $1.set.value }
        var boundaries = [Int: Int]()
        var previousSet: Int?
        for (offset, id) in points.evidence.contributingPointIDs.enumerated() {
            guard let set = setsByID[id], set != previousSet else { continue }
            boundaries[offset + 1] = set
            previousSet = set
        }
        setStarts = boundaries

        // Replay numbers actual rallies, whereas the balance also includes penalties.
        // Keep the effective ID from the fold, never a chart index or a superseded ID.
        var played = 0, penalties = 0
        var targets = [String: StoryPoint]()
        let recording = document.recording
        let segments = recording.segments.filter(\.finalized)
        // Sample sessions can have a full score log but only a short excerpt on disk.
        let excerpt: Range<Int>?
        if document.sample != nil, let sampleMedia,
           let video = sampleMedia.manifest.media.first(where: { $0.sessionId == document.id && $0.role == .sessionVideo }),
           case .available = sampleMedia.availability(mediaID: video.mediaId),
           video.coversSessionMs.fromMs < video.coversSessionMs.toMs {
            excerpt = video.coversSessionMs.fromMs..<video.coversSessionMs.toMs
        } else {
            excerpt = nil
        }
        for point in timeline.points {
            if point.kind == .penaltyPoint {
                penalties += 1
                targets[point.id] = StoryPoint(number: penalties, penalty: true, replayID: nil)
            } else {
                played += 1
                let playable = point.tStartMs.map { start in
                    guard start >= 0 else { return false }
                    if recording.mediaAvailable, !segments.isEmpty {
                        return segments.contains { start >= $0.startMs && start - $0.startMs < $0.durationMs }
                    }
                    return excerpt?.contains(start) == true
                } ?? false
                targets[point.id] = StoryPoint(number: played, penalty: false, replayID: playable ? point.id : nil)
            }
        }
        storyPoints = points.evidence.contributingPointIDs.compactMap { targets[$0] }
        lines = try StatsEngine.lines(timeline, sample: isSample)
        try Task.checkCancellation()
    }

    /// The saved roster order distinguishes teammates when they share a name.
    private static func serverOptions(sideA: [SessionPlayer], sideB: [SessionPlayer]) -> [DoublesServer] {
        func nameKey(_ player: SessionPlayer) -> String {
            player.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        }
        let roster = sideA + sideB
        let needsPositions = Set(roster.map(nameKey)).count < roster.count
        func options(_ players: [SessionPlayer], side: Side) -> [DoublesServer] {
            players.enumerated().map { index, player in
                let name = player.displayName
                guard needsPositions else { return DoublesServer(id: player.id, displayName: name) }
                let person = player.isSelf ? String(localized: "\(name) (you)", table: "Sessions.MatchOverview") : name
                // Put the unique team position first. A player's name can itself contain "(you)" or a position.
                let label = side == .a
                    ? String(localized: "Team A, player \(index + 1) · \(person)", table: "Sessions.MatchOverview")
                    : String(localized: "Team B, player \(index + 1) · \(person)", table: "Sessions.MatchOverview")
                return DoublesServer(id: player.id, displayName: label)
            }
        }
        return options(sideA, side: .a) + options(sideB, side: .b)
    }

    /// A provisional or unfinished fold never earns a WIN label.
    var winner: Side? {
        guard !match.provisional, match.status != .inProgress, match.status != .notStarted,
              let winner = match.winner.value else { return nil }
        return Side(rawValue: winner.rawValue)
    }

    var flaggedCount: Int {
        if case .count(let count) = stat("review.needsReview")?.value { return count }
        return 0
    }

    func stat(_ name: String, side: Side? = nil) -> DerivedStat? {
        lines.first { $0.key == StatKey(stat: name, side: side) }?.stat
    }

    func stat(_ name: String, server: String) -> DerivedStat? {
        lines.first { $0.key == StatKey(stat: name, server: server) }?.stat
    }
}
