import CoreMedia
import JovraCore
import JovraMedia
import XCTest
@testable import Jovra

/// T62: memory while recording. A 30-minute recording through the real capture engine and the simulator fixture
/// camera (the source, preset, clock and library the capture route uses on the simulator) must peak at no more
/// than 300 MB and grow by less than 20 MB between minute 5 and minute 30. The footprint (phys_footprint, the
/// number the system's memory limit is enforced on) is read every 5 s in this process, which is the app itself.
///
/// The run is long, so it runs only when `JOVRA_PERF_RECORDING_MINUTES` is set: the nightly workflow
/// (`scripts/ios/perf-smoke.sh --long`) sets it to 30. Other runs report it as skipped, never as passed.
@MainActor
final class RecordingMemoryPerformanceTests: XCTestCase {
    static let environmentKey = "JOVRA_PERF_RECORDING_MINUTES"
    static let sampleInterval: Duration = .seconds(5)

    func testThirtyMinuteFixtureRecordingMemory() async throws {
        guard let raw = ProcessInfo.processInfo.environment[Self.environmentKey], !raw.isEmpty else {
            throw XCTSkip("The 30-minute recording runs in the nightly job: scripts/ios/perf-smoke.sh --long sets \(Self.environmentKey)=30.")
        }
        let minutes = try XCTUnwrap(Int(raw).flatMap { (1...60).contains($0) ? $0 : nil }, "\(Self.environmentKey) is whole minutes, 1–60")
        let seconds = Double(minutes * 60)
        // Minutes 5 to 30 of a 30-minute run; a shorter local run keeps the same proportions (1/6 to the end).
        let growthFrom = seconds / 6

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("perf-recording-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        let source = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let clock = RealtimeCaptureClock()
        // The capture route's fixture camera stops after 60 s; this run asks the same source for the whole length.
        let camera = FixtureCamera(url: source, duration: CMTime(seconds: seconds + 30, preferredTimescale: 600), clock: clock)
        let capture = NativeCaptureCoordinator(library: library, source: camera, clock: clock)
        try await capture.prepare(seed: ReplayFixtures.seed(), preset: CaptureRecordingPlan.defaultPreset, microphone: .notRequested)

        var samples: [MemorySample] = []
        func sample(_ elapsed: Double) {
            if let bytes = PhysicalFootprint.current() { samples.append(MemorySample(seconds: elapsed, bytes: bytes)) }
        }
        let start = ContinuousClock.now
        try await capture.start()
        while true {
            let elapsed = PerformanceStatistics.seconds(ContinuousClock.now - start)
            sample(elapsed)
            if elapsed >= seconds { break }
            try await Task.sleep(for: Self.sampleInterval)
        }
        try await capture.stop()
        try await capture.leaveScreen()
        let saved = try XCTUnwrap(capture.savedRecording, "the recording is saved")
        XCTAssertTrue(saved.mediaAvailable)
        let recordedMs = saved.segments.filter(\.finalized).map(\.durationMs).reduce(0, +)
        XCTAssertGreaterThanOrEqual(recordedMs, Int(seconds * 1_000) - 10_000, "the whole run was recorded, not a short clip")

        let report = RecordingMemoryReport(samples: samples, growthFrom: growthFrom, to: seconds)
        let budget = try PerformanceBudget.load()
        let peak = budget.verdict(.recordingPeakMemory, value: report.peakMB)
        let growth = budget.verdict(.recordingMemoryGrowth, value: report.growthMB)
        let details: [String: Any] = [
            "minutes": minutes, "samples": report.sampleCount, "recordedMs": recordedMs,
            "growthWindowSeconds": [growthFrom, seconds], "footprintMB": samples.map { $0.megabytes },
        ]
        PerformanceReport.record(peak, details: details, in: self)
        PerformanceReport.record(growth, details: details, in: self)
        XCTAssertTrue(peak.passed, peak.line)
        XCTAssertTrue(growth.passed, growth.line)
    }
}
