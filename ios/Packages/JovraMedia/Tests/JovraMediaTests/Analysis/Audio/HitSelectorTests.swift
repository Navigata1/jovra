import Foundation
import Testing
@testable import JovraMedia

@Suite("HitSelector: which sounds are probable racket contacts")
struct HitSelectorTests {
    private func sound(_ at: Double, _ strength: Double = 3, level: Double = -10, bright: Double = 2_500) -> SoundOnset {
        SoundOnset(timeUs: Int64((at * 1_000_000).rounded()), strength: strength, levelDB: level, brightnessHz: bright)
    }

    private func hits(_ onsets: [SoundOnset]) -> [Double] {
        HitSelector().hits(among: onsets).map { Double($0.timeUs) / 1_000_000 }
    }

    @Test func keepsARallyAndDropsTheBouncesBetweenItsHits() {
        var onsets: [SoundOnset] = []
        for n in 0..<6 {
            onsets.append(sound(Double(n) * 1.3 + 2))
            onsets.append(sound(Double(n) * 1.3 + 2.7, 1.6, level: -16, bright: 1_700))
        }
        #expect(hits(onsets) == (0..<6).map { Double($0) * 1.3 + 2 })
    }

    @Test func aLoudBounceDoesNotReplaceAQuieterFarHit() {
        // Near hits are strong, far hits are not, and the near bounces are as strong as the far hits.
        let near = [2.0, 4.6, 7.2], far = [3.3, 5.9, 8.5], bounces = [4.0, 6.6]
        let onsets = (near.map { sound($0) } + far.map { sound($0, 1.5, level: -22) } + bounces.map { sound($0, 1.5, level: -20) })
            .sorted { $0.timeUs < $1.timeUs }
        #expect(hits(onsets) == (near + far).sorted())
    }

    @Test func quieterAndDullerIsAnotherCourtButQuieterAloneIsNot() {
        let own = (0..<8).map { sound(Double($0) * 1.2 + 1) }
        let otherCourt = [12.0, 13.2, 14.4].map { sound($0, 2.4, level: -22, bright: 1_600) }
        let farEnd = [20.0, 21.2, 22.4].map { sound($0, 2.4, level: -22, bright: 2_400) }
        #expect(hits(own + otherCourt + farEnd) == (own + farEnd).map { Double($0.timeUs) / 1_000_000 })
    }

    @Test func aWeakSoundOnItsOwnIsNotAHitButAStrongOneIs() {
        let rally = (0..<8).map { sound(Double($0) * 1.2 + 1) }
        #expect(hits(rally + [sound(20, 1)]).count == 8)
        #expect(hits(rally + [sound(20, 3)]).count == 9)
    }

    @Test func aBusyRecordingIsNotOneLongRally() {
        // Ten minutes: a six-hit rally every 30 seconds, over two weak sounds a second that never stop.
        var rallies: [Double] = []
        for rally in 0..<20 { for hit in 0..<6 { rallies.append(Double(rally) * 30 + 3 + Double(hit) * 1.3) } }
        var background: [SoundOnset] = []
        for step in 0..<1_200 {
            let at = Double(step) * 0.5 + 0.11 * Double(step % 3)
            if !rallies.contains(where: { abs($0 - at) < 0.15 }) { background.append(sound(at, 1.2, level: -25)) }
        }
        #expect(hits(rallies.map { sound($0) } + background) == rallies)
    }

    @Test func noSoundsGiveNoHits() {
        #expect(hits([]).isEmpty)
    }

    @Test func inputOrderDoesNotMatter() {
        let onsets = (0..<9).map { sound(Double($0) * 1.1 + 1, $0.isMultiple(of: 2) ? 3 : 2) }
        #expect(hits(onsets.reversed()) == hits(onsets))
    }
}
