import Foundation
import Testing
@testable import JovraMedia

@Suite("HitDetector: a long recording read in windows")
struct HitDetectorTests {
    private static let rallies = [2.0, 31, 58.6].flatMap { start in (0..<5).map { start + Double($0) * 1.27 } }
    private static let sound = CourtSound(seconds: 75, clicks: rallies.map { .init(at: $0) }
        // A hit just before, on and just after a window's edge.
        + [.init(at: 44.99), .init(at: 46), .init(at: 47.002)])

    private func windowed(_ windowMs: Int) -> [SoundOnset] {
        let samples = Self.sound.samples, total = 75_000
        return stride(from: 0, to: total, by: windowMs).flatMap { start in
            let end = min(start + windowMs, total)
            let read = HitDetector.rangeToRead(startMs: start, endMs: end, segmentStartMs: 0, segmentEndMs: total)
            return HitDetector.onsets(startMs: start, endMs: end, samples: Array(samples[(read.lowerBound * 48)..<(read.upperBound * 48)]),
                                      rate: 48_000, samplesStartMs: read.lowerBound)
        }
    }

    @Test(arguments: [1_000, 15_000, 30_000, 45_000]) func windowsGiveTheSameSoundsAsTheWholeRecording(windowMs: Int) {
        let whole = windowed(75_000)
        #expect(whole.count == 18)
        #expect(windowed(windowMs) == whole)
    }

    @Test func theWindowNeverReadsPastItsSegment() {
        #expect(HitDetector.rangeToRead(startMs: 30_000, endMs: 60_000, segmentStartMs: 30_000, segmentEndMs: 60_500) == 30_000..<60_500)
        #expect(HitDetector.rangeToRead(startMs: 30_000, endMs: 60_000, segmentStartMs: 0, segmentEndMs: 90_000) == 29_000..<61_000)
    }

    @Test func aRallyWithBouncesGivesItsHitsOnly() {
        let hits = (0..<6).map { 1.5 + Double($0) * 1.3 }
        let sound = CourtSound(seconds: 11, clicks: hits.map { .init(at: $0) }
            + hits.map { .init(at: $0 + 0.72, amplitude: 0.2, hertz: 1_500, decay: 0.004) })
        let onsets = HitDetector.onsets(startMs: 0, endMs: 11_000, samples: sound.samples, rate: 48_000, samplesStartMs: 0)
        #expect(onsets.count == 12)
        let found = HitDetector.hits(among: onsets).map { Double($0.timeUs) / 1_000_000 }
        #expect(found.count == hits.count)
        for (a, b) in zip(found, hits) { #expect(abs(a - b) < 0.005) }
    }
}
