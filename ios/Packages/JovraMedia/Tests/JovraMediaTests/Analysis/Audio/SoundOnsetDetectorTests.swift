import Foundation
import Testing
@testable import JovraMedia

@Suite("SoundOnsetDetector: sudden sounds and when they start")
struct SoundOnsetDetectorTests {
    private let detector = SoundOnsetDetector()

    private func times(_ onsets: [SoundOnset]) -> [Double] { onsets.map { Double($0.timeUs) / 1_000_000 } }

    private func expect(_ onsets: [SoundOnset], at expected: [Double], within tolerance: Double = 0.005,
                        sourceLocation: SourceLocation = #_sourceLocation) {
        let found = times(onsets)
        #expect(found.count == expected.count, "found \(found)", sourceLocation: sourceLocation)
        for (a, b) in zip(found, expected) { #expect(abs(a - b) <= tolerance, "\(a) for \(b)", sourceLocation: sourceLocation) }
    }

    @Test func findsEachClickWithinFiveMilliseconds() {
        let at = [0.8, 2.013, 3.4567, 5.1]
        let sound = CourtSound(seconds: 6, clicks: at.map { .init(at: $0) })
        expect(detector.onsets(in: sound.samples, rate: sound.rate, startUs: 0), at: at)
    }

    @Test func reportsTimesOnTheSessionClock() {
        let sound = CourtSound(seconds: 3, clicks: [.init(at: 1.5)])
        expect(detector.onsets(in: sound.samples, rate: sound.rate, startUs: 60_000_000), at: [61.5])
    }

    @Test func hearsNothingInSilenceOrSteadyNoise() {
        #expect(detector.onsets(in: [Float](repeating: 0, count: 48_000 * 4), rate: 48_000, startUs: 0).isEmpty)
        #expect(detector.onsets(in: CourtSound(seconds: 60, clicks: []).samples, rate: 48_000, startUs: 0).isEmpty)
        #expect(detector.onsets(in: CourtSound(seconds: 20, clicks: [], hiss: 0.1).samples, rate: 48_000, startUs: 0).isEmpty)
    }

    @Test func anEchoRightAfterAHitIsNotASecondHit() {
        let sound = CourtSound(seconds: 3, clicks: [.init(at: 1), .init(at: 1.09, amplitude: 0.3)])
        expect(detector.onsets(in: sound.samples, rate: sound.rate, startUs: 0), at: [1])
    }

    @Test func aQuietRecordingIsHeardToo() {
        let sound = CourtSound(seconds: 4, clicks: [.init(at: 1, amplitude: 0.03), .init(at: 2.4, amplitude: 0.03)], hiss: 0.0001)
        expect(detector.onsets(in: sound.samples, rate: sound.rate, startUs: 0), at: [1, 2.4])
    }

    @Test(arguments: [44_100.0, 32_000]) func otherSampleRatesWork(rate: Double) {
        let sound = CourtSound(rate: rate, seconds: 4, clicks: [.init(at: 1.1), .init(at: 2.7)])
        expect(detector.onsets(in: sound.samples, rate: rate, startUs: 0), at: [1.1, 2.7])
    }

    @Test func shortOrEmptyInputIsSafe() {
        #expect(detector.onsets(in: [], rate: 48_000, startUs: 0).isEmpty)
        #expect(detector.onsets(in: [Float](repeating: 0.2, count: 500), rate: 48_000, startUs: 0).isEmpty)
        #expect(detector.onsets(in: [Float](repeating: 0.2, count: 5_000), rate: 0, startUs: 0).isEmpty)
    }

    @Test func aFartherSoundIsQuieterAndDuller() throws {
        let sound = CourtSound(seconds: 4, clicks: [.init(at: 1), .init(at: 2.5, amplitude: 0.15, hertz: 1_600, decay: 0.004)])
        let onsets = detector.onsets(in: sound.samples, rate: sound.rate, startUs: 0)
        try #require(onsets.count == 2)
        #expect(onsets[0].levelDB - onsets[1].levelDB > 8)
        #expect(onsets[1].brightnessHz < onsets[0].brightnessHz * 0.8)
    }
}
