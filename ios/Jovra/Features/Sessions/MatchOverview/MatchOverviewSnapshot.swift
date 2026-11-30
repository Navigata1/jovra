import Foundation
import JovraCore

/// A read-only projection of one saved match. No original video, cache or analysis is read.
struct MatchOverviewSnapshot: Sendable {
    enum LoadError: Error { case notAMatch }
    let title: String
    let isSample: Bool
    let sideNames: [Side: String]
    let focus: Side
    let match: TimelineMatchSummary
    let sets: [TimelineSetRecord]
    let matchDurationMs: Int?
    let videoDurationMs: Int?
    let points: DerivedStat
    private let lines: [StatLine]

    init(document: SessionDocument) throws {
        guard document.match != nil else { throw LoadError.notAMatch }
        let timeline = try ScoringEngine.fold(ScoringInput(session: document))
        title = document.title
        isSample = document.sample != nil
        func name(_ ids: [String]) -> String {
            ids.compactMap { id in document.players.first { $0.id == id }?.displayName }.joined(separator: " / ")
        }
        sideNames = [.a: name(document.sides?.A ?? []), .b: name(document.sides?.B ?? [])]
        let selfID = document.players.first(where: \.isSelf)?.id
        focus = selfID.map { document.sides?.B.contains($0) == true } == true ? .b : .a
        match = timeline.match
        sets = timeline.sets
        matchDurationMs = try StatsEngine.compute(timeline).durationMs.value
        videoDurationMs = document.recording.durationMs
        points = try StatsEngine.stat(.points, in: timeline, sample: isSample)
        lines = [] // Test-first: the saved-match stat projection is not connected yet.
    }

    func stat(_ name: String, side: Side? = nil) -> DerivedStat? {
        lines.first { $0.key == StatKey(stat: name, side: side) }?.stat
    }
}
