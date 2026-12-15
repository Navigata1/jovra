import Foundation

/// Picks the probable racket contacts (GLOSSARY: Hit) out of the sounds in a recording.
///
/// Sound alone cannot tell a hit from a bounce, so the choice uses the rhythm of play: in a rally a hit follows a
/// hit after about 0.9 to 2.4 seconds, and the bounce falls between them. Of all ways to choose sounds that keep
/// this rhythm, it takes the one with the most strength. A sound that is both much quieter and much duller than
/// the recording's clearest ones is taken to come from another court. A quieter sound alone is not, because the
/// far end of this court is quieter too.
public struct HitSelector: Sendable {
    public struct Parameters: Equatable, Sendable {
        /// What a sound must be worth, as a share of a clear hit, to be in a rally: the lower bound in a recording
        /// with few sounds, the upper in a busy one. Where sounds are many, some always fall in rhythm by chance,
        /// and a low bar joins a whole match into one rally. The price is that quiet far-end hits are lost there.
        /// These bounds were set on synthetic clips and on sound counts from unlabelled real recordings, so how
        /// right they are on a real court is not known.
        public var cost = 0.3...0.6
        /// The sounds per minute at which each bound applies.
        public var soundsPerMinute = 60.0...120.0
        /// What starting a rally costs on top, so a weak sound on its own is not a rally.
        public var rallyCost = 0.35
        /// No hit follows another sooner than this.
        public var shortestGap = 0.5
        /// Gaps from here to `longestEasyGap` cost nothing.
        public var shortestEasyGap = 0.9
        public var longestEasyGap = 2.4
        /// From this gap on a new rally starts (`RallySegmentParameters.defaultRallyGapMs`).
        public var rallyGap = 3.0
        /// The cost of the shortest gap, falling to nothing at `shortestEasyGap`. It is high on purpose: the bounce
        /// that ends almost every rally comes this soon after a hit, and quick volleys are rarer, so the second of
        /// two quick volleys is usually missed.
        public var fastGapCost = 1.9
        public var slowGapCost = 0.2
        /// Another court: at least this much quieter than a clear hit (twice as far away), and its brightness under
        /// this share.
        public var fartherDB = 6.0
        public var fartherBrightness = 0.8
        /// A clear hit is the median of the strongest sounds: this many for each minute, and at least three, so one
        /// clap or a ball against the phone does not set the standard.
        public var clearHitsPerMinute = 6.0

        public init() {}
    }

    public var parameters: Parameters

    public init(parameters: Parameters = Parameters()) { self.parameters = parameters }

    /// The chosen sounds in time order.
    public func hits(among onsets: [SoundOnset]) -> [SoundOnset] {
        let ordered = onsets.sorted { ($0.timeUs, $0.strength) < ($1.timeUs, $1.strength) }
        guard let clear = clearHit(ordered) else { return [] }
        let own = ordered.filter {
            !($0.levelDB < clear.levelDB - parameters.fartherDB && $0.brightnessHz < clear.brightnessHz * parameters.fartherBrightness)
        }
        return bestRhythm(own, clearStrength: clear.strength, cost: cost(of: ordered))
    }

    /// The bar for this recording, from how busy it is with sounds of any kind. A short recording counts as half
    /// a minute.
    private func cost(of onsets: [SoundOnset]) -> Double {
        guard let first = onsets.first, let last = onsets.last else { return parameters.cost.lowerBound }
        let perMinute = Double(onsets.count) / max(0.5, Double(last.timeUs - first.timeUs) / 60_000_000)
        let quiet = parameters.soundsPerMinute.lowerBound, busy = parameters.soundsPerMinute.upperBound
        let share = min(1, max(0, (perMinute - quiet) / (busy - quiet)))
        return parameters.cost.lowerBound + share * (parameters.cost.upperBound - parameters.cost.lowerBound)
    }

    /// What a clear hit sounds like in this recording. Nil when there are no sounds.
    private func clearHit(_ onsets: [SoundOnset]) -> SoundOnset? {
        guard let first = onsets.first, let last = onsets.last else { return nil }
        let minutes = Double(last.timeUs - first.timeUs) / 60_000_000
        let count = min(onsets.count, max(3, Int((minutes * parameters.clearHitsPerMinute).rounded())))
        let strongest = onsets.sorted { ($1.strength, $0.timeUs) < ($0.strength, $1.timeUs) }.prefix(count)
        func median(_ value: KeyPath<SoundOnset, Double>) -> Double { strongest.map { $0[keyPath: value] }.sorted()[count / 2] }
        return SoundOnset(timeUs: 0, strength: median(\.strength), levelDB: median(\.levelDB), brightnessHz: median(\.brightnessHz))
    }

    /// The best-scoring sequence that ends at one sound.
    private struct Chain {
        var score: Double
        var previous: Int?
    }

    private func bestRhythm(_ onsets: [SoundOnset], clearStrength: Double, cost: Double) -> [SoundOnset] {
        guard clearStrength > 0 else { return [] }
        var chains: [Chain] = []
        // The best chain ending at or before each sound, for starting a new rally after it.
        var bestSoFar: [Int] = []
        var settled = 0
        for (index, onset) in onsets.enumerated() {
            func gap(_ earlier: Int) -> Double { Double(onset.timeUs - onsets[earlier].timeUs) / 1_000_000 }
            while settled < index, gap(settled) >= parameters.rallyGap { settled += 1 }
            var best = Chain(score: -parameters.rallyCost, previous: nil)
            if settled > 0 {
                let before = bestSoFar[settled - 1]
                let score = chains[before].score - parameters.rallyCost
                if chains[before].score > 0 { best = Chain(score: score, previous: before) }
            }
            for earlier in settled..<index {
                guard let wait = gapCost(gap(earlier)) else { continue }
                let score = chains[earlier].score - wait
                if score > best.score { best = Chain(score: score, previous: earlier) }
            }
            best.score += min(1, onset.strength / clearStrength) - cost
            chains.append(best)
            if let last = bestSoFar.last, chains[last].score >= best.score { bestSoFar.append(last) } else { bestSoFar.append(index) }
        }
        guard let end = bestSoFar.last, chains[end].score > 0 else { return [] }
        var chosen: [SoundOnset] = []
        var next: Int? = end
        while let index = next {
            chosen.append(onsets[index])
            next = chains[index].previous
        }
        return chosen.reversed()
    }

    /// What a gap inside a rally costs; nil when no hit can follow that soon.
    private func gapCost(_ gap: Double) -> Double? {
        let p = parameters
        if gap < p.shortestGap { return nil }
        if gap < p.shortestEasyGap { return p.fastGapCost * (p.shortestEasyGap - gap) / (p.shortestEasyGap - p.shortestGap) }
        if gap <= p.longestEasyGap { return 0 }
        return p.slowGapCost * (gap - p.longestEasyGap) / (p.rallyGap - p.longestEasyGap)
    }
}
