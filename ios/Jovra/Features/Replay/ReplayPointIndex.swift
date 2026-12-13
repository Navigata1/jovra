import JovraCore

/// One point as Replay shows it, read from one fold of the session's log (hard rule 4: nothing is cached across
/// edits). The score fields are the score *before* the point; names and order follow the session's sides, A first.
struct ReplayPoint: Identifiable, Equatable, Sendable {
    /// The effective event id (the correcting event's id for a corrected point).
    let id: String
    /// The id of the event that first created the point, which stroke tags and bookmarks refer to.
    let originID: String
    /// 1-based position among the session's points.
    let number: Int
    let setNumber: Int?
    let gameNumber: Int?
    let isTiebreak: Bool
    let serverName: String?
    let serverSide: Side?
    /// Games before the point, side A then side B.
    let games: SideCounts?
    /// The point call before the point, side A then side B ("30", "15"; "AD"; tie-break counts).
    let calls: (a: String, b: String)?
    let shots: Int?
    let winner: Side?
    let winnerName: String?
    let provenance: Provenance
    let needsReview: Bool
    let isBreakPoint: Bool
    let endType: TimelinePointRecordEndType
    let serveNumber: Int?
    let startMs: Int?
    let endMs: Int?

    var isEstimated: Bool { provenance == .estimated }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.number == rhs.number && lhs.games == rhs.games && lhs.calls?.a == rhs.calls?.a
            && lhs.calls?.b == rhs.calls?.b && lhs.winner == rhs.winner && lhs.needsReview == rhs.needsReview
            && lhs.provenance == rhs.provenance && lhs.serverSide == rhs.serverSide && lhs.shots == rhs.shots
    }

    /// "Point 42 · 8 shots".
    var title: String {
        let point = String(localized: "Point \(JovraFormat.count(number))", table: "Replay",
                           comment: "Point card title, e.g. “Point 42”")
        guard let shots else { return point }
        return point + " · " + Self.shotsText(shots)
    }

    /// "Set 1 · Game 8 · Alex serving · 4–3, 30–15" (the score before the point, the player's side first).
    var detail: String {
        var parts: [String] = []
        if let setNumber { parts.append(String(localized: "Set \(JovraFormat.count(setNumber))", table: "Replay")) }
        if isTiebreak {
            parts.append(String(localized: "Tie-break", table: "Replay"))
        } else if let gameNumber {
            parts.append(String(localized: "Game \(JovraFormat.count(gameNumber))", table: "Replay"))
        }
        if let serverName { parts.append(String(localized: "\(serverName) serving", table: "Replay")) }
        if let score = scoreText { parts.append(score) }
        return parts.joined(separator: " · ")
    }

    /// "4–3, 30–15".
    var scoreText: String? {
        guard let games, let calls else { return nil }
        return JovraFormat.count(games.A) + "–" + JovraFormat.count(games.B) + ", " + calls.a + "–" + calls.b
    }

    /// What VoiceOver reads for the point in the Points rotor and on the timeline (user story 354):
    /// "Point 42, 4–3, 30–15, Alex serving, 8 shots, Alex won, needs review".
    var spokenLabel: String {
        var parts = [String(localized: "Point \(JovraFormat.count(number))", table: "Replay")]
        if let games, let calls {
            parts.append(JovraFormat.count(games.A) + "–" + JovraFormat.count(games.B))
            parts.append(calls.a + "–" + calls.b)
        }
        if let serverName { parts.append(String(localized: "\(serverName) serving", table: "Replay")) }
        if let shots { parts.append(Self.shotsText(shots)) }
        if let winnerName { parts.append(String(localized: "\(winnerName) won", table: "Replay")) }
        if isEstimated { parts.append(String(localized: "estimated", table: "Replay", comment: "Spoken point status")) }
        if needsReview { parts.append(String(localized: "needs review", table: "Replay", comment: "Spoken point status")) }
        return parts.joined(separator: ", ")
    }

    var endTypeText: String {
        switch endType {
        case .ace: String(localized: "Ace", table: "Replay")
        case .serviceWinner: String(localized: "Service winner", table: "Replay")
        case .doubleFault: String(localized: "Double fault", table: "Replay")
        case .winner: String(localized: "Winner", table: "Replay")
        case .forcedError: String(localized: "Forced error", table: "Replay")
        case .unforcedError: String(localized: "Unforced error", table: "Replay")
        case .hindrance: String(localized: "Hindrance", table: "Replay")
        case .penalty: String(localized: "Penalty", table: "Replay")
        case .unknown: String(localized: "Unknown", table: "Replay")
        }
    }

    var serveText: String {
        if endType == .doubleFault { return String(localized: "Double fault", table: "Replay") }
        switch serveNumber {
        case 1: return String(localized: "1st serve in", table: "Replay")
        case 2: return String(localized: "2nd serve in", table: "Replay")
        default: return String(localized: "Unknown", table: "Replay")
        }
    }

    static func shotsText(_ count: Int) -> String {
        count == 1 ? String(localized: "1 shot", table: "Replay")
            : String(localized: "\(JovraFormat.count(count)) shots", table: "Replay", comment: "Shot count, e.g. “8 shots”")
    }
}

/// The scoreboard overlay's content: the score before the current point, one row per side.
struct ScoreboardState: Equatable, Sendable {
    struct Row: Equatable, Sendable {
        let side: Side
        let name: String
        let games: Int
        let points: String
        let isServing: Bool
    }
    struct FinalResult: Equatable, Sendable {
        let scoreline: String
        let winnerName: String?
        let playerNames: [String]
    }
    let rows: [Row]
    let finalResult: FinalResult?

    init(rows: [Row], finalResult: FinalResult? = nil) {
        self.rows = rows
        self.finalResult = finalResult
    }
}

/// Every point of one fold, with the lookups Replay needs: filters, the point at the playhead and the scoreboard.
struct ReplayPointIndex: Sendable {
    let points: [ReplayPoint]
    let nameA: String
    let nameB: String
    let selfSide: Side?
    private let scoreAfterLastPoint: ScoreboardState?
    private let strokesByOrigin: [String: Set<SessionShotStroke>]

    init(document: SessionDocument, timeline: MatchTimeline) {
        let name: (Side) -> String = { side in
            let id = side == .a ? document.sides?.A.first : document.sides?.B.first
            return document.players.first { $0.id == id }?.displayName
                ?? (side == .a ? String(localized: "Player A", table: "Replay") : String(localized: "Player B", table: "Replay"))
        }
        nameA = name(.a)
        nameB = name(.b)
        let selfID = document.players.first(where: \.isSelf)?.id
        selfSide = selfID.flatMap { id in
            document.sides?.A.contains(id) == true ? .a : (document.sides?.B.contains(id) == true ? .b : nil)
        }
        var strokes: [String: Set<SessionShotStroke>] = [:]
        for shot in document.shots ?? [] {
            guard let point = shot.pointId else { continue }
            strokes[point, default: []].insert(shot.stroke)
        }
        strokesByOrigin = strokes
        let replacedBy = Dictionary(timeline.history.superseded.map { ($0.by, $0.id) }, uniquingKeysWith: { first, _ in first })
        func origin(_ id: String) -> String {
            var current = id
            var visited: Set<String> = []
            while let previous = replacedBy[current], visited.insert(current).inserted { current = previous }
            return current
        }
        let players = document.players
        let names = (a: nameA, b: nameB)
        var built: [ReplayPoint] = []
        for record in timeline.points where record.kind == .point {
            built.append(Self.point(record, number: built.count + 1, origin: origin(record.id), players: players, names: names))
        }
        points = built
        scoreAfterLastPoint = Self.trailingScore(timeline, names: names)
    }

    private static func point(_ record: TimelinePointRecord, number: Int, origin: String,
                              players: [SessionPlayer], names: (a: String, b: String)) -> ReplayPoint {
        let serverSide = record.serverSide.value.flatMap { Side(rawValue: $0.rawValue) }
        let winner = record.winner.value.flatMap { Side(rawValue: $0.rawValue) }
        let serverName = record.server.value.flatMap { id in players.first { $0.id == id }?.displayName }
            ?? serverSide.map { $0 == .a ? names.a : names.b }
        return ReplayPoint(
            id: record.id, originID: origin, number: number,
            setNumber: record.set.value.map { $0 + 1 }, gameNumber: record.gameInSet.value.map { $0 + 1 },
            isTiebreak: record.tiebreak.value != nil, serverName: serverName, serverSide: serverSide,
            games: record.before.value?.games, calls: calls(record.call.value, serverSide: serverSide),
            shots: record.strokeCount.value, winner: winner, winnerName: winner.map { $0 == .a ? names.a : names.b },
            provenance: record.provenance,
            needsReview: record.reviewState != .reviewed || record.provenance == .estimated,
            isBreakPoint: record.pressure.value?.breakPoint == true,
            endType: record.endType, serveNumber: record.serveNumber.value?.rawValue,
            startMs: record.tStartMs, endMs: record.tEndMs)
    }

    /// `next` is the fold's score after its final event. A finished match has a result, not a next point call.
    private static func trailingScore(_ timeline: MatchTimeline, names: (a: String, b: String)) -> ScoreboardState? {
        if let next = timeline.next.value, let call = calls(next.call, serverSide: next.serverSide) {
            return ScoreboardState(rows: [
                .init(side: .a, name: names.a, games: next.before.games.A, points: call.a, isServing: next.serverSide == .a),
                .init(side: .b, name: names.b, games: next.before.games.B, points: call.b, isServing: next.serverSide == .b),
            ])
        }
        guard !timeline.match.provisional,
              [.completed, .retired, .defaulted, .walkover].contains(timeline.match.status),
              let scoreline = timeline.match.scoreline.value, !scoreline.isEmpty else { return nil }
        let winner = timeline.match.winner.value.flatMap { Side(rawValue: $0.rawValue) }
        // Some terminal outcomes have no set record. Retain the known final result without inventing games.
        let rows: [ScoreboardState.Row] = timeline.sets.last.map { set in [
            .init(side: .a, name: names.a, games: set.games.A, points: "—", isServing: false),
            .init(side: .b, name: names.b, games: set.games.B, points: "—", isServing: false),
        ] } ?? []
        return ScoreboardState(rows: rows, finalResult: .init(scoreline: scoreline,
            winnerName: winner.map { $0 == .a ? names.a : names.b }, playerNames: [names.a, names.b]))
    }

    /// The call with side A first.
    private static func calls(_ call: TimelineCall?, serverSide: Side?) -> (a: String, b: String)? {
        guard let call, let serverSide else { return nil }
        let server: String, receiver: String
        switch call {
        case .points(let value): server = value.server.rawValue; receiver = value.receiver.rawValue
        case .tiebreak(let value): server = JovraFormat.count(value.server); receiver = JovraFormat.count(value.receiver)
        case .deuce: server = "40"; receiver = "40"
        case .advantage(let value):
            let advantage = String(localized: "AD", table: "Replay", comment: "Advantage in a scoreboard")
            let serverHas = value.side == serverSide
            server = serverHas ? advantage : "40"; receiver = serverHas ? "40" : advantage
        }
        return serverSide == .a ? (server, receiver) : (receiver, server)
    }

    func points(matching filter: ReplayPointFilter) -> [ReplayPoint] {
        points.filter { matches($0, filter) }
    }

    func matches(_ point: ReplayPoint, _ filter: ReplayPointFilter) -> Bool {
        switch filter {
        case .all: true
        case .serves: strokesByOrigin[point.originID]?.contains(.serve) == true
        case .forehands: strokesByOrigin[point.originID]?.contains(.forehand) == true
        case .myPoints: selfSide != nil && point.winner == selfSide
        case .breakPoints: point.isBreakPoint
        case .shortPoints: (point.shots ?? Int.max) <= ReplayPointFilter.shortPointShots
        case .needsReview: point.needsReview
        }
    }

    // A point with only a start is known at that instant. Never infer its duration.
    private func contains(_ point: ReplayPoint, time: Int) -> Bool {
        guard let start = point.startMs else { return false }
        return start <= time && time <= (point.endMs ?? start)
    }

    /// The point containing the playhead; between points, the next one; after the last, the last.
    func point(atSessionMs time: Int) -> ReplayPoint? {
        if let containing = points.last(where: { contains($0, time: time) }) {
            return containing
        }
        return points.first { ($0.startMs ?? .max) > time } ?? points.last
    }

    /// Containing-point boundaries stay inclusive. Only footage strictly after the last timed point uses
    /// the final fold; an explicitly selected untimed point retains its before-point score.
    func scoreboard(atSessionMs time: Int, selectedPointID: String? = nil) -> ScoreboardState? {
        guard let current = point(atSessionMs: time) else { return nil }
        if contains(current, time: time) {
            return scoreboard(before: current)
        }
        if let selected = selectedPointID.flatMap({ id in points.first { $0.id == id } }),
           selected.startMs == nil || selected.endMs == nil {
            return scoreboard(before: selected)
        }
        if let end = points.compactMap(\.endMs).max(), time > end {
            guard points.last?.endMs != nil else { return nil }
            return scoreAfterLastPoint
        }
        guard current.startMs != nil, current.endMs != nil else { return nil }
        return scoreboard(before: current)
    }

    func scoreboard(before point: ReplayPoint) -> ScoreboardState? {
        guard let games = point.games, let calls = point.calls else { return nil }
        return ScoreboardState(rows: [
            .init(side: .a, name: nameA, games: games.A, points: calls.a, isServing: point.serverSide == .a),
            .init(side: .b, name: nameB, games: games.B, points: calls.b, isServing: point.serverSide == .b),
        ])
    }

    func name(_ side: Side) -> String { side == .a ? nameA : nameB }
}

/// The filter chips (user stories 159–160). Stroke filters read the player's manual stroke tags only: automatic
/// stroke classification is not switched on (ADR-0031 keeps it `disabled` until its gate passes).
enum ReplayPointFilter: String, CaseIterable, Identifiable, Sendable {
    case all, serves, forehands, myPoints, breakPoints, shortPoints, needsReview

    /// "Short points" are rallies of at most this many shots (screens.md S10 §6, "≤5 shots").
    static let shortPointShots = 5

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: String(localized: "All points", table: "Replay")
        case .serves: String(localized: "Serves", table: "Replay")
        case .forehands: String(localized: "Forehands", table: "Replay")
        case .myPoints: String(localized: "My points", table: "Replay")
        case .breakPoints: String(localized: "Break points", table: "Replay")
        case .shortPoints: String(localized: "Short points", table: "Replay")
        case .needsReview: String(localized: "Needs review", table: "Replay")
        }
    }

    var emptyTitle: String {
        switch self {
        case .all: String(localized: "No points yet", table: "Replay")
        case .serves: String(localized: "No tagged serves yet", table: "Replay")
        case .forehands: String(localized: "No tagged forehands yet", table: "Replay")
        case .myPoints: String(localized: "No points won yet", table: "Replay")
        case .breakPoints: String(localized: "No break points yet", table: "Replay")
        case .shortPoints: String(localized: "No short points yet", table: "Replay")
        case .needsReview: String(localized: "Nothing needs review", table: "Replay")
        }
    }

    var emptyMessage: String {
        switch self {
        case .all: String(localized: "Play the video and mark who won each point as it ends.", table: "Replay")
        case .serves, .forehands: String(localized: "Tag strokes in Point details. The whole video can still be scrubbed.", table: "Replay")
        case .myPoints, .breakPoints, .shortPoints: String(localized: "Score more points to fill this filter. The whole video can still be scrubbed.", table: "Replay")
        case .needsReview: String(localized: "Every point has been reviewed.", table: "Replay")
        }
    }

    init(_ route: PointFilter?) {
        switch route {
        case .needsReview: self = .needsReview
        case .all, .unscored, nil: self = .all
        }
    }
}
