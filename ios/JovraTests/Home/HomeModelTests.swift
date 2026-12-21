import Foundation
import JovraCore
import Testing
@testable import Jovra

/// Home's model: it reads the stored sessions, folds them into the dashboard away from the main actor (the folds
/// replay every match through the scoring and stats engines), and publishes only the newest load's result.
@Suite("Home model")
@MainActor
struct HomeModelTests {
    private let launch = LaunchConfiguration()

    @Test("The dashboard and its next steps are folded off the main actor")
    func foldsOffTheMainActor() async throws {
        let sessions = try HomeTestFixtures.ownMatches(count: 4)
        let thread = ThreadRecord()
        let model = HomeModel(source: { _, _ in sessions }, build: { documents, now in
            thread.record(isMain: Thread.isMainThread)
            return HomeDashboard.make(sessions: documents, now: now, timeZone: HomeTestFixtures.chicago)
        })
        await model.load(library: .unavailable, launch: launch)
        #expect(thread.calls == [false])
        guard case .loaded(let dashboard) = model.phase, case .populated(let overview) = dashboard.content else {
            Issue.record("Home did not publish a populated dashboard: \(model.phase)")
            return
        }
        #expect(overview.sessionCount == 4)
    }

    /// Several hundred sessions of the player's own: 400 copies of the 54-minute "Jon vs Alex" (first serves in 40 of
    /// 60), two a day for 200 days. The four weeks ending Oct 6 hold 28 days × 2 = 56 of them.
    @Test("Several hundred sessions: correct numbers, and the main actor keeps running while Home folds them",
          .timeLimit(.minutes(2)))
    func severalHundredSessions() async throws {
        let sessions = try HomeTestFixtures.ownMatches(count: 400)
        let clock = ContinuousClock()
        let foldTime = clock.measure {
            _ = HomeDashboard.make(sessions: sessions, now: .now, timeZone: HomeTestFixtures.chicago)
        }
        let model = HomeModel(source: { _, _ in sessions }, build: { documents, now in
            HomeDashboard.make(sessions: documents, now: now, timeZone: HomeTestFixtures.chicago)
        })
        let heartbeat = MainActorHeartbeat(clock: clock)
        heartbeat.start()
        let started = clock.now
        await model.load(library: .unavailable, launch: launch)
        let finished = clock.now
        heartbeat.stop()
        let stall = heartbeat.longestGap(from: started, to: finished)
        print("Home fold of \(sessions.count) sessions: \(foldTime) on its own; load took \(finished - started); longest main-actor stall \(stall)")

        // The fold is long enough that doing it on the main actor would freeze the screen for longer than the bound.
        #expect(foldTime > Self.stallBound, "the fixture must be large enough to show a main-actor fold")
        #expect(stall < Self.stallBound, "the main actor stalled for \(stall) while Home folded \(sessions.count) sessions")

        guard case .loaded(let dashboard) = model.phase, case .populated(let overview) = dashboard.content else {
            Issue.record("Home did not publish a populated dashboard: \(model.phase)")
            return
        }
        #expect(overview.isSample == false)
        #expect(overview.sessionCount == 56)
        #expect(overview.onCourtSeconds == 56 * 54 * 60)
        #expect(overview.firstServes.ratio.n == 40)
        #expect(overview.firstServes.ratio.d == 60)
        #expect(overview.latest.id == "home-own-1")
        #expect(overview.trend.weeks.map { $0.ratio.pct.value } == [67, 67, 67, 67])
        #expect(dashboard.nextSteps.isEmpty, "every copy is reviewed and backed up")
    }

    @Test("An older load that finishes later never replaces the newer result")
    func newestLoadWins() async throws {
        let sessions = try HomeTestFixtures.ownMatches(count: 3)
        let calls = CallCounter()
        let model = HomeModel(source: { _, _ in
            if await calls.next() == 1 {
                try await Task.sleep(for: .milliseconds(400))
                return sessions
            }
            return []
        }, build: { documents, now in
            HomeDashboard.make(sessions: documents, now: now, timeZone: HomeTestFixtures.chicago)
        })
        async let older: Void = model.load(library: .unavailable, launch: launch)
        try await Task.sleep(for: .milliseconds(100))
        await model.load(library: .unavailable, launch: launch)
        await older
        #expect(model.phase == .loaded(HomeDashboard(playerName: nil, content: .empty, nextSteps: [])))
    }

    /// Longer than a few frames: a stall this long is a visible freeze.
    private static let stallBound = Duration.milliseconds(250)
}

/// Whether each call ran on the main thread.
private final class ThreadRecord: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Bool] = []
    func record(isMain: Bool) { lock.withLock { values.append(isMain) } }
    var calls: [Bool] { lock.withLock { values } }
}

private actor CallCounter {
    private var count = 0
    func next() -> Int { count += 1; return count }
}

/// Ticks on the main actor every few milliseconds; a long gap between ticks is a main-actor stall.
@MainActor
private final class MainActorHeartbeat {
    private let clock: ContinuousClock
    private var beats: [ContinuousClock.Instant] = []
    private var task: Task<Void, Never>?

    init(clock: ContinuousClock) { self.clock = clock }

    func start() {
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                beats.append(clock.now)
                try? await Task.sleep(for: .milliseconds(2))
            }
        }
    }

    func stop() { task?.cancel() }

    func longestGap(from start: ContinuousClock.Instant, to end: ContinuousClock.Instant) -> Duration {
        let marks = [start] + beats.filter { $0 > start && $0 < end } + [end]
        return zip(marks, marks.dropFirst()).map { $1 - $0 }.max() ?? .zero
    }
}
