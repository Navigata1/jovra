import Foundation
import XCTest
@testable import Jovra

/// T62: the gate itself. The fixed thresholds load from the one file the checker script also reads, the
/// statistics are the ones the README names, and a breach (including the seeded 200 ms sleep) fails.
final class PerformanceBudgetTests: XCTestCase {
    func testTheFixedThresholdsAreTheApprovedOnes() throws {
        // A tripwire, not a tautology: changing a threshold needs lead approval (docs/spec/tickets.md, T62), and
        // this test is the line a reviewer sees change when someone edits performance-thresholds.json.
        let budget = try PerformanceBudget.load()
        XCTAssertEqual(budget[.coldLaunch], .init(limit: 1.5, unit: "s", bound: .atMost))
        XCTAssertEqual(budget[.refold], .init(limit: 50, unit: "ms", bound: .atMost))
        XCTAssertEqual(budget[.replaySeekP95], .init(limit: 200, unit: "ms", bound: .atMost))
        XCTAssertEqual(budget[.libraryScrollHitchRatio], .init(limit: 5, unit: "ms/s", bound: .atMost))
        XCTAssertEqual(budget[.recordingPeakMemory], .init(limit: 300, unit: "MB", bound: .atMost))
        XCTAssertEqual(budget[.recordingMemoryGrowth], .init(limit: 20, unit: "MB", bound: .under))
        XCTAssertEqual(Set(budget.metrics.keys), Set(PerformanceMetric.allCases.map(\.rawValue)), "no unlisted metric")
    }

    func testAtMostPassesOnTheLimitAndUnderDoesNot() throws {
        let budget = try PerformanceBudget.load()
        XCTAssertTrue(budget.verdict(.refold, value: 50).passed)
        XCTAssertFalse(budget.verdict(.refold, value: 50.01).passed)
        XCTAssertTrue(budget.verdict(.recordingMemoryGrowth, value: 19.99).passed)
        XCTAssertFalse(budget.verdict(.recordingMemoryGrowth, value: 20).passed, "growth must stay under 20 MB")
        XCTAssertFalse(budget.verdict(.refold, value: .nan).passed, "a missing number is a failure, never a pass")
        XCTAssertEqual(budget.verdict(.refold, value: 12.345).line, "PERF refold 12.35 ms (limit at most 50 ms) PASS")
    }

    func testNearestRankPercentile() {
        let values = (1...100).map(Double.init).shuffled()
        XCTAssertEqual(PerformanceStatistics.percentile(values, 95), 95)
        XCTAssertEqual(PerformanceStatistics.percentile(values, 50), 50)
        XCTAssertEqual(PerformanceStatistics.percentile(values, 100), 100)
        XCTAssertEqual(PerformanceStatistics.percentile([7, 3, 9], 95), 9, "nearest rank of three samples is the largest")
        XCTAssertTrue(PerformanceStatistics.percentile([], 95).isNaN)
        XCTAssertEqual(PerformanceStatistics.mean([2, 4, 9]), 5)
    }

    func testRecordingMemoryReportReadsPeakAndMedianGrowthBetweenMinutes5And30() {
        let mb = 1_048_576.0
        // 150 MB until minute 5, then a slow 0.5 MB/min climb, with one 40 MB spike right at minute 5.
        let samples = stride(from: 0.0, through: 1_800, by: 5).map { second -> MemorySample in
            var megabytes = 150 + max(0, second - 300) / 60 * 0.5
            if second == 300 { megabytes += 40 }
            return MemorySample(seconds: second, bytes: UInt64(megabytes * mb))
        }
        let report = RecordingMemoryReport(samples: samples, growthFrom: 300, to: 1_800)
        XCTAssertEqual(report.peakMB, 190, accuracy: 0.01, "the spike is the peak")
        // Medians: 5:00–6:00 is 150.29 MB (the spike is one of 13 samples), 29:00–30:00 is 162.25 MB.
        XCTAssertEqual(report.growthMB, 11.96, accuracy: 0.01, "a one-sample spike does not move the median window")
        XCTAssertEqual(report.sampleCount, samples.count)
    }

    func testRecordingMemoryReportWithNoSamplesFails() throws {
        let report = RecordingMemoryReport(samples: [], growthFrom: 300, to: 1_800)
        XCTAssertTrue(report.peakMB.isNaN)
        XCTAssertTrue(report.growthMB.isNaN)
        XCTAssertFalse(try PerformanceBudget.load().verdict(.recordingPeakMemory, value: report.peakMB).passed)
    }

    func testFootprintOfThisProcessIsReadable() throws {
        let bytes = try XCTUnwrap(PhysicalFootprint.current())
        XCTAssertGreaterThan(bytes, 1_048_576, "the test host's own footprint is at least 1 MB")
    }

    /// The in-suite negative control: the timing helper the refold test uses, around a 200 ms sleep, breaches the
    /// 50 ms refold threshold. scripts/ios/perf-negative-fold.sh puts the same sleep inside ScoringEngine.fold itself.
    func testASeeded200msSleepBreachesTheRefoldThreshold() throws {
        let elapsed = try PerformanceStatistics.milliseconds { Thread.sleep(forTimeInterval: 0.2) }
        let verdict = try PerformanceBudget.load().verdict(.refold, value: elapsed)
        XCTAssertGreaterThanOrEqual(elapsed, 200)
        XCTAssertFalse(verdict.passed, verdict.line)
        XCTAssertTrue(verdict.line.hasSuffix("FAIL"), verdict.line)
    }
}
