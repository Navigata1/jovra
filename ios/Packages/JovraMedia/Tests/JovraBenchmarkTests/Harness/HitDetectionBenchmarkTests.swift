import Foundation
import JovraBenchmark
import struct JovraCore.HitCandidate
import enum JovraCore.RallySegmenter
import JovraMedia
import Testing

/// T34: audio hit detection on the synthetic corpus. These clips hold clean clicks over a quiet hiss, so passing
/// here shows that the method works as designed. It does not show that it works on a real court.
@Suite("Audio hit detection on the synthetic corpus")
struct HitDetectionBenchmarkTests {
    static let catalog = MediaFixtureCatalog.repository()
    static let recordURL = catalog.root.appendingPathComponent("spec/benchmarks/audio/hitDetection.gate.json")

    static func record() throws -> BenchmarkRecord {
        try JSONDecoder().decode(BenchmarkRecord.self, from: Data(contentsOf: recordURL))
    }

    @Test("the committed record covers every held-out clip and passes the registry gate")
    func committedRecord() throws {
        let record = try Self.record()
        let heldOut = try Self.catalog.truths(inSet: "corpus").filter { $0.split == .heldOut }.map(\.id)
        #expect(Set(record.clips.map(\.truthId)) == Set(heldOut))
        #expect(record.capabilityId == HitDetector.capabilityID)
        #expect(record.estimator.methodVersion == HitDetector.version)
        #expect(record.mode == .gate)
        #expect(record.verdict?.passed == true)
    }

    /// The same hits on every machine, each within a millisecond. The times are not compared exactly: another
    /// macOS decodes the clips' compressed sound a few samples differently (0.4 ms at most on the hosted runner),
    /// far inside the gate's 50 ms.
    @Test("the detector still finds the committed record's hits")
    func reproducible() async throws {
        let committed = try Self.record()
        let fresh = try await EstimatorRegistry.rerun(committed, harness: BenchmarkHarness(catalog: Self.catalog))
        #expect(fresh.verdict?.passed == committed.verdict?.passed)
        #expect(fresh.clips.map(\.truthId) == committed.clips.map(\.truthId))
        for (now, then) in zip(fresh.clips, committed.clips) {
            let found = try now.outputs.decode(as: [RationalTime].self).map(\.microseconds)
            let recorded = try then.outputs.decode(as: [RationalTime].self).map(\.microseconds)
            #expect(found.count == recorded.count, "\(then.truthId)")
            #expect(zip(found, recorded).allSatisfy { abs($0 - $1) <= 1_000 }, "\(then.truthId)")
        }
    }

    @Test("a detector that cannot tell another court apart fails the gate")
    func weakenedDetectorFails() async throws {
        var parameters = HitSelector.Parameters()
        parameters.fartherDB = .infinity
        let request = RunRequest(clipIDs: ["corpus/neighbour-s201", "corpus/neighbour-s202"], mode: .gate,
                                 floor: try Floor.capabilityGate(HitDetector.capabilityID, catalog: Self.catalog),
                                 capabilityId: HitDetector.capabilityID, runId: "weakened", at: Date(timeIntervalSince1970: 0))
        let weakened = HitDetectionEstimator(selector: HitSelector(parameters: parameters))
        let record = try await EstimatorRegistry.eventTimes(weakened)(BenchmarkHarness(catalog: Self.catalog), request)
        #expect(record.verdict?.passed == false)
    }

    /// The rallies the timeline would show, against the rallies the renderer played. Only their starts are compared:
    /// a rally ends when the ball is dead (GLOSSARY), about a second after its last hit, and that makes no sound to
    /// find. So `rally.segmentation` does not pass its own gate (boundary F1 at 1 s) here and is not claimed.
    @Test("rallies built from the held-out hits are the ones played, and their clips hold every hit")
    func rallies() throws {
        var hits = 0, kept = 0
        for clip in try Self.record().clips {
            let truth = try Self.catalog.truth(id: clip.truthId)
            let file = Self.catalog.truthDirectory.appendingPathComponent(clip.truthId + ".truth.json")
            let played = try JSONDecoder().decode(PlayedRallies.self, from: Data(contentsOf: file)).rallies ?? []
            guard !played.isEmpty else { continue }
            let candidates = try clip.outputs.decode(as: [RationalTime].self).enumerated().map { index, time in
                HitCandidate(id: "h\(index)", tMs: time.ms)
            }
            let points = try RallySegmenter.segment(hits: candidates, bookmarks: [],
                                                    parameters: .init(durationMs: truth.video.duration.ms)).candidates
            #expect(points.count == played.count, "\(clip.truthId)")
            #expect(zip(points, played).allSatisfy { abs($0.startMs - $1.start.ms) <= 10 }, "\(clip.truthId)")
            let events = truth.events ?? []
            hits += events.count
            kept += events.filter { event in points.contains { $0.clip.fromMs <= event.time.ms && event.time.ms < $0.clip.toMs } }.count
        }
        #expect(hits > 2_000)
        #expect(kept == hits)
    }

    private struct PlayedRallies: Decodable {
        struct Rally: Decodable { let start: RationalTime }
        let rallies: [Rally]?
    }
}

private extension RationalTime {
    var ms: Int { Int((Double(value) * 1_000 / Double(timescale)).rounded()) }
    var microseconds: Int { Int((Double(value) * 1_000_000 / Double(timescale)).rounded()) }
}
