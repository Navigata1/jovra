@preconcurrency import AVFoundation
import CoreMedia
import JovraCore
import JovraMedia
import XCTest
@testable import Jovra

/// T62: seek-to-frame latency in Replay, p95 at most 200 ms. The demo match opens through ReplayPlaybackModel on
/// its bundled synthetic 54-minute video, exactly as Replay opens it, and 100 seeded session times are sought
/// the way a point tap seeks. Each latency runs from the request until the decoded picture of the exact target
/// frame is available to draw (a video output on the player item, as the player layer draws from), and each
/// picture's own presentation time is checked, so a fast seek to the wrong or a stale frame cannot pass.
@MainActor
final class ReplaySeekPerformanceTests: XCTestCase {
    private let demoID = SessionID(rawValue: "b75c57d3-04df-5b4d-b969-32ed5cbfd97a")
    static let seekCount = 100
    static let seed: UInt64 = 0x7_462 // "T62"

    func testSeekToFrameP95IsAtMost200ms() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("perf-seek-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try LocalCaptureLibrary(root: root)
        try await library.installSampleContent(BundledSampleLibrary.load())
        let model = ReplayPlaybackModel()
        defer { model.close() }
        await model.open(library: library, session: demoID)
        XCTAssertEqual(model.state, .ready, "the demo match opens on its bundled sample video")
        let controller = try XCTUnwrap(model.controller)
        let durationMs = try XCTUnwrap(model.sessionDurationMs)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        try XCTUnwrap(controller.player.currentItem).add(output)

        // The first seek also starts the decoder; it is a warm-up and not counted.
        _ = try await seekAndDraw(model, controller, output, toSessionMs: durationMs / 2)

        var generator = SeededGenerator(seed: Self.seed)
        var latencies: [Double] = []
        var misses: [String] = []
        for _ in 0..<Self.seekCount {
            let target = Int(generator.next() % UInt64(durationMs))
            let expected = try XCTUnwrap(model.frame(atSessionMs: target))
            let (latency, drawn) = try await seekAndDraw(model, controller, output, toSessionMs: target)
            latencies.append(latency)
            if controller.currentFrame != expected || drawn != expected {
                misses.append("\(target) ms: expected frame \(expected), readout \(controller.currentFrame), drawn \(drawn.map(String.init) ?? "none")")
            }
        }
        XCTAssertEqual(misses, [], "every seek lands on its exact frame")

        let budget = try PerformanceBudget.load()
        let verdict = budget.verdict(.replaySeekP95, value: PerformanceStatistics.percentile(latencies, 95))
        PerformanceReport.record(verdict, details: [
            "seeks": latencies.count, "seed": Int(Self.seed),
            "p50Ms": PerformanceStatistics.percentile(latencies, 50), "maxMs": latencies.max() ?? .nan,
            "frameRate": controller.frameRate.framesPerSecond, "frameCount": controller.frameCount,
        ], in: self)
        XCTAssertTrue(verdict.passed, verdict.line)
    }

    /// Seeks like a point tap, then waits for the decoded picture at the landed time. Returns the milliseconds from
    /// the request to that picture and the frame the picture shows (nil when none arrived within 2 s).
    private func seekAndDraw(_ model: ReplayPlaybackModel, _ controller: PlaybackController, _ output: AVPlayerItemVideoOutput,
                             toSessionMs target: Int) async throws -> (Double, Int?) {
        let start = ContinuousClock.now
        await model.seek(toSessionMs: target)
        let itemTime = controller.player.currentTime()
        var drawn: Int?
        while drawn == nil, ContinuousClock.now - start < .seconds(2) {
            var shown = CMTime.invalid
            if output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: &shown) != nil, shown.isNumeric,
               CMTimeCompare(shown, itemTime) == 0 {
                drawn = controller.frameRate.frame(atSeconds: shown.seconds)
            } else {
                try await Task.sleep(for: .milliseconds(1))
            }
        }
        return (PerformanceStatistics.milliseconds(ContinuousClock.now - start), drawn)
    }
}

/// SplitMix64: a fixed seed gives the same seek targets on every machine and every run.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
