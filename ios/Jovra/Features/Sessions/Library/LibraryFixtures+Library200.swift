// l10n-lint: ignore-file (synthetic Sample fixtures for the -library library200 harness launch; their titles are data, not UI copy)
import Foundation
import JovraCore

/// T62: the 200-session library the scroll smoke measures (`-library library200`). Visibly labelled Sample sessions
/// with no media, like the facet fixtures, but enough of them to scroll: every kind, every facet value, notes,
/// exports, singles and practice cards, spread over five months newest first. Deterministic for a given clock.
extension LibraryFixtures {
    static let library200Count = 200

    private static let opponents = ["Alex", "Sam", "Chris", "Priya", "Morgan", "Taylor", "Jordan", "Riley"]
    private static let practiceTitles: [SessionDocumentSessionKind: String] = [
        .servePractice: "Serve practice", .strokePractice: "Forehand session", .rally: "Backhand rally",
        .drill: "Volley drill", .lesson: "Lesson with coach",
    ]
    private static let cycle: [SessionDocumentSessionKind] = [.match, .servePractice, .strokePractice, .match, .rally,
                                                              .practiceSet, .drill, .tiebreakOnly, .lesson, .match]

    static func library200Sessions(now: Date = .now) -> [SessionDocument] {
        let originals = SessionOriginalStateState.allCases.filter { $0 != .trashed }
        let analyses = SessionAnalysisState.allCases
        let reviews = SessionReviewState.allCases
        let archives = SessionArchiveStateState.allCases
        return (0..<library200Count).map { index in
            let kind = cycle[index % cycle.count]
            let opponent = opponents[(index / cycle.count) % opponents.count]
            let isMatch = LibraryFilter.matches.includes(kind)
            let title = isMatch ? "Jon vs \(opponent)" : practiceTitles[kind] ?? "Practice"
            let archive = archives[index % archives.count]
            return document(id: String(format: "library200-%03d", index + 1), title: title, kind: kind,
                            players: isMatch ? ["Jon", opponent] : ["Jon"],
                            notes: index.isMultiple(of: 7) ? "Court \(index % 6 + 1), windy" : nil,
                            // About two sessions every three days, newest first.
                            createdAt: now.addingTimeInterval(-Double(index) * 36 * 3_600 - 3_600),
                            durationMs: (12 + (index * 7) % 80) * 60_000,
                            original: originals[index % originals.count], analysis: analyses[index % analyses.count],
                            review: reviews[index % reviews.count], archive: archive,
                            archiveCopy: archive == .backedUp ? .original : nil, exports: index % 9 == 4 ? 1 : 0)
        }
    }
}
