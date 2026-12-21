import JovraCore
import XCTest
@testable import Jovra

/// T62: refolding the 124-point sample match must take at most 50 ms. "Refold" is the work a correction
/// recomputes in memory before Replay shows it (ReviewedPointModel.refresh): the scoring fold of the whole log,
/// the derived stats, and the replay point index. XCTClockMetric records it in the result bundle; the test
/// asserts on its own clock so a breach fails here, wherever the suite runs.
final class RefoldPerformanceTests: XCTestCase {
    private let demoID = "b75c57d3-04df-5b4d-b969-32ed5cbfd97a"

    func testRefoldingThe124PointSampleTakesAtMost50ms() throws {
        let content = try BundledSampleLibrary.load()
        let document = try XCTUnwrap(content.library.sessions.first { $0.id == demoID })
        let budget = try PerformanceBudget.load()
        var durations: [Double] = []
        var pointCounts: Set<Int> = []
        let options = XCTMeasureOptions()
        options.iterationCount = 10
        measure(metrics: [XCTClockMetric()], options: options) {
            do {
                var points = 0
                durations.append(try PerformanceStatistics.milliseconds { points = try Self.refold(document) })
                pointCounts.insert(points)
            } catch {
                XCTFail("refold threw \(error)")
            }
        }
        XCTAssertEqual(pointCounts, [124], "every refold indexes the sample's 124 points")
        XCTAssertEqual(durations.count, options.iterationCount + 1, "XCTest runs one warm-up plus the measured iterations")
        let measured = Array(durations.dropFirst())
        let verdict = budget.verdict(.refold, value: PerformanceStatistics.mean(measured))
        PerformanceReport.record(verdict, details: [
            "iterationsMs": measured, "maxMs": measured.max() ?? .nan, "points": 124,
        ], in: self)
        XCTAssertTrue(verdict.passed, verdict.line)
    }

    /// The correction path's in-memory recompute, returning the number of indexed points.
    static func refold(_ document: SessionDocument) throws -> Int {
        let timeline = try ScoringEngine.fold(ScoringInput(session: document))
        _ = try StatsEngine.compute(timeline)
        return ReplayPointIndex(document: document, timeline: timeline).points.count
    }
}
