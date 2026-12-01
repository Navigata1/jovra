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
    struct DoublesServer: Sendable {
        let id: String
        let displayName: String
    }
    let doublesServers: [DoublesServer]
    private let lines: [StatLine]

    init(document: SessionDocument) throws {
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
        matchDurationMs = try StatsEngine.compute(timeline).durationMs.value
        videoDurationMs = document.recording.durationMs
        points = try StatsEngine.stat(.points, in: timeline, sample: isSample)
        lines = try StatsEngine.lines(timeline, sample: isSample)
        try Task.checkCancellation()
    }

    /// The saved roster order distinguishes teammates when they share a name.
    private static func serverOptions(sideA: [SessionPlayer], sideB: [SessionPlayer]) -> [DoublesServer] {
        func nameKey(_ player: SessionPlayer) -> String {
            player.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        }
        let names = Dictionary(grouping: sideA + sideB, by: nameKey)
        func options(_ players: [SessionPlayer], side: Side) -> [DoublesServer] {
            players.enumerated().map { index, player in
                let name = player.displayName
                let label: String
                if names[nameKey(player)]?.count == 1 { label = name }
                else if player.isSelf {
                    label = String(localized: "\(name) (you)", table: "Sessions.MatchOverview")
                } else if side == .a {
                    label = String(localized: "\(name) (Team A, player \(index + 1))", table: "Sessions.MatchOverview")
                } else {
                    label = String(localized: "\(name) (Team B, player \(index + 1))", table: "Sessions.MatchOverview")
                }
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
