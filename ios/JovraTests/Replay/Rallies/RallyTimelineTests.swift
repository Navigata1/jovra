import Foundation
import JovraCore
import Testing
@testable import Jovra

/// What Replay shows about rallies, from hit times and the player's verdicts. Expected numbers are worked out by hand.
@Suite("Rally timeline")
struct RallyTimelineTests {
    /// Two rallies, 4.4 s apart.
    private static let hits = [1_000, 2_200, 3_600, 8_000, 9_500]

    @Test("hits three seconds apart or more start a new rally")
    func rallies() throws {
        let timeline = try RallyTimeline(hitTimesMs: Self.hits, durationMs: 12_000)
        #expect(timeline.rallies.map { $0.hits.map(\.tMs) } == [[1_000, 2_200, 3_600], [8_000, 9_500]])
        #expect(timeline.hitCount == 5)
        #expect(timeline.rallies[0].lengthMs == 2_600)
        #expect(timeline.rallies[0].betweenHitsMs == 1_300)
    }

    @Test("times given twice or out of order count once")
    func unordered() throws {
        let timeline = try RallyTimeline(hitTimesMs: [2_200, 1_000, 2_200], durationMs: 5_000)
        #expect(timeline.rallies.map { $0.hits.map(\.tMs) } == [[1_000, 2_200]])
    }

    @Test("a rejected hit stays to be put back, but no number counts it")
    func rejected() throws {
        let timeline = try RallyTimeline(hitTimesMs: Self.hits, durationMs: 12_000, verdicts: [3_600: .rejected])
        let rally = timeline.rallies[0]
        #expect(rally.hits.count == 3)
        #expect(rally.counted.map(\.tMs) == [1_000, 2_200])
        #expect(rally.lengthMs == 1_200)
        #expect(rally.betweenHitsMs == 1_200)
        #expect(timeline.hitCount == 4)
    }

    @Test("a rally is an estimate until every hit in it is decided")
    func provenance() throws {
        let some = try RallyTimeline(hitTimesMs: Self.hits, durationMs: 12_000, verdicts: [1_000: .confirmed, 2_200: .rejected])
        #expect(some.rallies[0].provenance == .estimated)
        let all = try RallyTimeline(hitTimesMs: Self.hits, durationMs: 12_000,
                                    verdicts: [1_000: .confirmed, 2_200: .rejected, 3_600: .confirmed])
        #expect(all.rallies[0].provenance == .reviewed)
        #expect(all.rallies[1].provenance == .estimated)
    }

    @Test("one hit, or none left, has no length and no time between hits")
    func single() throws {
        let one = try RallyTimeline(hitTimesMs: [4_000], durationMs: 9_000).rallies[0]
        #expect(one.lengthMs == nil && one.betweenHitsMs == nil)
        #expect(RallyText.summary(one) == "1 hit")
        let none = try RallyTimeline(hitTimesMs: [4_000], durationMs: 9_000, verdicts: [4_000: .rejected]).rallies[0]
        #expect(RallyText.summary(none) == "0 hits")
    }

    @Test("a held run says what it is waiting for")
    func hold() {
        #expect(RallyText.hold(.lowBattery) == "Low battery. Plug in to continue.")
        #expect(RallyText.hold(.criticalHeat) == "Waiting for your iPhone to cool down")
    }

    @Test("no hits is an empty timeline, not an error")
    func empty() throws {
        let timeline = try RallyTimeline(hitTimesMs: [], durationMs: 9_000)
        #expect(timeline.rallies.isEmpty)
        #expect(timeline.nearestRally(to: 100) == nil)
    }

    @Test("the playhead belongs to a rally from its first hit until just after its last")
    func playhead() throws {
        let timeline = try RallyTimeline(hitTimesMs: Self.hits, durationMs: 12_000)
        #expect(timeline.rally(at: 999) == nil)
        #expect(timeline.rally(at: 1_000)?.id == 1_000)
        #expect(timeline.rally(at: 5_100)?.id == 1_000)
        #expect(timeline.rally(at: 5_101) == nil)
        #expect(timeline.nearestRally(to: 5_000)?.id == 1_000)
        #expect(timeline.nearestRally(to: 7_000)?.id == 8_000)
    }
}

@Suite("Hit verdicts on disk")
struct HitReviewStoreTests {
    private func store() -> HitReviewStore {
        HitReviewStore(file: FileManager.default.temporaryDirectory
            .appendingPathComponent("JOVRA-hits-\(UUID().uuidString)").appendingPathComponent("s.json"))
    }

    private func decision(_ ms: Int, _ verdict: HitVerdict?) -> HitReviewStore.Decision {
        .init(hitMs: ms, verdict: verdict, source: "model:audio.hitDetection@1.0.0", at: Date(timeIntervalSince1970: 1_000))
    }

    @Test("decisions are added in order and read back; nothing saved yet is empty")
    func append() throws {
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.file.deletingLastPathComponent()) }
        #expect(try store.decisions().isEmpty)
        try store.append([decision(1_000, .rejected)])
        try store.append([decision(1_000, nil), decision(2_000, .confirmed)])
        #expect(try store.decisions() == [decision(1_000, .rejected), decision(1_000, nil), decision(2_000, .confirmed)])
    }

    @Test("an unreadable file is an error and is never overwritten")
    func damaged() throws {
        let store = store()
        defer { try? FileManager.default.removeItem(at: store.file.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: store.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: store.file)
        #expect(throws: (any Error).self) { try store.append([decision(1_000, .confirmed)]) }
        #expect(try Data(contentsOf: store.file) == Data("not json".utf8))
    }

    @Test("the last decision wins, and taking one back leaves no verdict")
    func latest() {
        let decisions = [decision(1_000, .confirmed), decision(1_000, .rejected), decision(2_000, .rejected), decision(2_000, nil)]
        #expect(HitReviewStore.verdicts(decisions, for: [1_000, 2_000]) == [1_000: .rejected])
    }

    @Test("a decision follows the same sound when a later method times it a little differently")
    func matching() {
        let decisions = [decision(1_000, .rejected)]
        #expect(HitReviewStore.verdicts(decisions, for: [1_060, 1_400]) == [1_060: .rejected])
        #expect(HitReviewStore.verdicts(decisions, for: [1_061]).isEmpty)
        #expect(HitReviewStore.verdicts(decisions, for: []).isEmpty)
    }
}
