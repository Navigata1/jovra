import Darwin
import Foundation
import XCTest

/// The T62 metrics, keyed as in performance-thresholds.json.
enum PerformanceMetric: String, CaseIterable, Sendable {
    case coldLaunch, refold, replaySeekP95, libraryScrollHitchRatio, recordingPeakMemory, recordingMemoryGrowth
}

/// The fixed thresholds (issue #64). The one source is performance-thresholds.json beside this file, read here and
/// by scripts/ios/perf-check.py; changing a value needs lead approval.
struct PerformanceBudget: Decodable {
    struct Threshold: Decodable, Equatable {
        enum Bound: String, Decodable { case atMost, under }
        var limit: Double
        var unit: String
        var bound: Bound

        func admits(_ value: Double) -> Bool {
            guard value.isFinite else { return false }
            switch bound {
            case .atMost: return value <= limit
            case .under: return value < limit
            }
        }
    }

    struct Verdict: Equatable {
        var metric: PerformanceMetric
        var value: Double
        var threshold: Threshold
        var passed: Bool { threshold.admits(value) }

        /// One grep-able line per metric, e.g. "PERF refold 12.35 ms (limit at most 50 ms) PASS".
        var line: String {
            let bound = threshold.bound == .atMost ? "at most" : "under"
            let shown = value.isFinite ? String(format: "%.2f", value) : "no value"
            let limit = String(format: "%g", threshold.limit)
            return "PERF \(metric.rawValue) \(shown) \(threshold.unit) (limit \(bound) \(limit) \(threshold.unit)) \(passed ? "PASS" : "FAIL")"
        }
    }

    let metrics: [String: Threshold]

    subscript(metric: PerformanceMetric) -> Threshold? { metrics[metric.rawValue] }

    func verdict(_ metric: PerformanceMetric, value: Double) -> Verdict {
        // A metric missing from the file fails rather than passing on an invented limit.
        Verdict(metric: metric, value: value, threshold: self[metric] ?? .init(limit: -.infinity, unit: "?", bound: .atMost))
    }

    static func load() throws -> PerformanceBudget {
        let bundle = Bundle(for: PerformanceBudgetTests.self)
        guard let url = bundle.url(forResource: "performance-thresholds", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: "performance-thresholds.json in JovraTests"])
        }
        return try JSONDecoder().decode(PerformanceBudget.self, from: Data(contentsOf: url))
    }
}

enum PerformanceStatistics {
    /// Nearest-rank percentile (the smallest sample with at least `p` percent of samples at or below it); NaN when empty.
    static func percentile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else { return .nan }
        let sorted = values.sorted()
        let rank = Int((p / 100 * Double(sorted.count)).rounded(.up))
        return sorted[min(max(rank, 1), sorted.count) - 1]
    }

    static func mean(_ values: [Double]) -> Double {
        values.isEmpty ? .nan : values.reduce(0, +) / Double(values.count)
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return .nan }
        let sorted = values.sorted(), middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    static func milliseconds(_ duration: Duration) -> Double { seconds(duration) * 1_000 }

    static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    /// Wall-clock milliseconds `work` takes on the continuous clock.
    static func milliseconds(_ work: () throws -> Void) throws -> Double {
        let start = ContinuousClock.now
        try work()
        return milliseconds(ContinuousClock.now - start)
    }
}

struct MemorySample: Equatable {
    var seconds: Double
    var bytes: UInt64
    var megabytes: Double { Double(bytes) / 1_048_576 }
}

/// Peak and growth over a recording's footprint samples. Growth compares the median of the minute starting at
/// `growthFrom` with the median of the minute ending at `to`, so one transient sample at either mark (a segment
/// rollover, a decoder buffer) does not decide the verdict; the peak is the single largest sample.
struct RecordingMemoryReport {
    static let window: Double = 60
    let samples: [MemorySample]
    let peakMB: Double
    let growthMB: Double
    var sampleCount: Int { samples.count }

    init(samples: [MemorySample], growthFrom: Double, to end: Double) {
        self.samples = samples
        peakMB = samples.map(\.megabytes).max() ?? .nan
        func median(_ from: Double, _ to: Double) -> Double {
            PerformanceStatistics.median(samples.filter { $0.seconds >= from && $0.seconds <= to }.map(\.megabytes))
        }
        growthMB = median(end - Self.window, end) - median(growthFrom, growthFrom + Self.window)
    }
}

/// This process's physical footprint (task_vm_info.phys_footprint): what Xcode's memory gauge shows and what the
/// system's per-app memory limit applies to.
enum PhysicalFootprint {
    static func current() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : nil
    }
}

/// Puts a verdict where a reader and scripts/ios/perf-check.py find it: a PERF line in the log and a kept
/// `perf-<metric>` JSON attachment in the result bundle.
enum PerformanceReport {
    static func record(_ verdict: PerformanceBudget.Verdict, details: [String: Any], in testCase: XCTestCase) {
        print(verdict.line)
        var payload = details
        payload["metric"] = verdict.metric.rawValue
        payload["value"] = verdict.value.isFinite ? verdict.value : NSNull()
        payload["limit"] = verdict.threshold.limit
        payload["unit"] = verdict.threshold.unit
        payload["bound"] = verdict.threshold.bound.rawValue
        payload["passed"] = verdict.passed
        payload["line"] = verdict.line
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .prettyPrinted]) else {
            XCTFail("the \(verdict.metric.rawValue) report is not JSON: \(payload)")
            return
        }
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        attachment.name = "perf-\(verdict.metric.rawValue)"
        attachment.lifetime = .keepAlways
        testCase.add(attachment)
    }
}
