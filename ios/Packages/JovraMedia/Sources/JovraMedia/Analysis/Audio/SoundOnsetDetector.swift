import Accelerate
import Foundation

/// A sudden sound in the recording: when it starts and what it is like. It is not yet a hit (GLOSSARY): a bounce,
/// a step or another court can make one too. `HitSelector` decides which are probable racket contacts.
public struct SoundOnset: Codable, Equatable, Hashable, Sendable {
    /// The start, in microseconds on the session clock.
    public var timeUs: Int64
    /// How far the 1–8 kHz band rises above the half second on either side, over the whole start of the sound.
    public var strength: Double
    /// The loudness of that band at its peak, relative to full scale.
    public var levelDB: Double
    /// The centre of the sound's spectrum. Distance and soft surfaces lower it.
    public var brightnessHz: Double

    public init(timeUs: Int64, strength: Double, levelDB: Double, brightnessHz: Double) {
        self.timeUs = timeUs; self.strength = strength; self.levelDB = levelDB; self.brightnessHz = brightnessHz
    }
}

/// Finds sudden sounds by spectral flux (docs/research/technical-feasibility.md §5): the rise of the compressed
/// 1–8 kHz spectrum from one 5 ms step to the next, where it stands clear of its own surroundings. Each is then
/// timed on the waveform itself, which is finer than a step. Pure: the same samples give the same onsets.
public struct SoundOnsetDetector: Sendable {
    public struct Parameters: Equatable, Sendable {
        public var lowHz = 1_000.0
        public var highHz = 8_000.0
        public var hopSeconds = 0.005
        /// Surroundings on each side that set the threshold.
        public var contextSeconds = 0.5
        /// How many median absolute deviations above the median a rise must stand.
        public var deviations = 6.0
        /// The least rise that counts at all, so steady noise has no onsets. The weakest racket contact in the one
        /// real recording measured so far was 0.45.
        public var minimumRise = 0.25
        /// Two sounds closer than this are one.
        public var refractorySeconds = 0.150

        public init() {}
    }

    public var parameters: Parameters

    public init(parameters: Parameters = Parameters()) { self.parameters = parameters }

    private static let log2Frame = 10
    private static let frame = 1 << log2Frame
    private static let compression: Float = 100
    /// Frames on each side that a peak must be the highest of.
    private static let peakReach = 6
    /// Steps on each side of a peak that belong to the same start: the analysis frame is about four steps long.
    private static let startReach = 2

    /// The onsets in mono `samples`, ordered by time. `startUs` is the session time of the first sample.
    public func onsets(in samples: [Float], rate: Double, startUs: Int64) -> [SoundOnset] {
        guard rate > 0, samples.count > Self.frame * 2 else { return [] }
        let hop = max(1, Int((parameters.hopSeconds * rate).rounded()))
        guard let spectra = Spectra(samples: samples, rate: rate, hop: hop, frame: Self.frame, log2Frame: Self.log2Frame,
                                    lowHz: parameters.lowHz, highHz: parameters.highHz, compression: Self.compression) else { return [] }
        let peaks = strongestApart(candidates(spectra.flux, hop: hop, rate: rate), hop: hop, rate: rate)
        return peaks.map { peak in
            let start = startSample(near: peak.frame * hop + Self.frame / 2, in: samples, rate: rate)
            let loudest = spectra.loudestFrame(from: peak.frame)
            return SoundOnset(timeUs: startUs + Int64((Double(start) / rate * 1_000_000).rounded()),
                              strength: Self.rounded(peak.rise), levelDB: Self.rounded(spectra.levelDB(loudest)),
                              brightnessHz: Self.rounded(spectra.brightness(loudest)))
        }
        .sorted { $0.timeUs < $1.timeUs }
    }

    private struct Peak {
        var frame: Int
        /// The rise over the steps around the peak. One step alone depends on where the sound falls between steps.
        var rise: Double
    }

    private func candidates(_ flux: [Float], hop: Int, rate: Double) -> [Peak] {
        let reach = Self.peakReach
        let context = max(reach, Int((parameters.contextSeconds * rate / Double(hop)).rounded()))
        guard flux.count > reach * 2 else { return [] }
        return (reach..<(flux.count - reach)).compactMap { index in
            let value = flux[index]
            guard value >= Float(parameters.minimumRise), value == flux[(index - reach)...(index + reach)].max() else { return nil }
            let around = flux[max(0, index - context)...min(flux.count - 1, index + context)].sorted()
            let median = around[around.count / 2]
            let deviation = around.map { abs($0 - median) }.sorted()[around.count / 2]
            let rise = Double(value - median)
            guard rise >= parameters.minimumRise, rise > parameters.deviations * Double(deviation) else { return nil }
            let whole = flux[(index - Self.startReach)...(index + Self.startReach)].reduce(Float(0)) { $0 + max(0, $1 - median) }
            return Peak(frame: index, rise: Double(whole))
        }
    }

    /// Of sounds closer together than the refractory time, only the strongest.
    private func strongestApart(_ peaks: [Peak], hop: Int, rate: Double) -> [Peak] {
        let apart = parameters.refractorySeconds * rate / Double(hop)
        var kept: [Peak] = []
        for peak in peaks.sorted(by: { ($1.rise, $0.frame) < ($0.rise, $1.frame) })
        where kept.allSatisfy({ Double(abs($0.frame - peak.frame)) >= apart }) {
            kept.append(peak)
        }
        return kept
    }

    /// Where the waveform starts to move fastest within 20 ms of `centre`: the steepest rise of its
    /// sample-to-sample change, averaged over a millisecond.
    private func startSample(near centre: Int, in samples: [Float], rate: Double) -> Int {
        let reach = Int(0.020 * rate), millisecond = max(1, Int(0.001 * rate))
        let from = max(1, centre - reach), to = min(samples.count - millisecond * 2, centre + reach)
        guard from < to else { return min(max(0, centre), samples.count - 1) }
        func change(_ index: Int) -> Float { abs(samples[index] - samples[index - 1]) }
        var before = (max(1, from - millisecond)..<from).reduce(Float(0)) { $0 + change($1) }
        var after = (from..<(from + millisecond)).reduce(Float(0)) { $0 + change($1) }
        var best = from, steepest = after - before
        for index in (from + 1)..<to {
            before += change(index - 1) - (index - 1 - millisecond >= 1 ? change(index - 1 - millisecond) : 0)
            after += change(index + millisecond - 1) - change(index - 1)
            if after - before > steepest { steepest = after - before; best = index }
        }
        return best
    }

    private static func rounded(_ value: Double) -> Double { (value * 1_000).rounded() / 1_000 }
}

/// The band's spectrum at every step: its rise, and what is needed to describe the sound at a peak.
private struct Spectra {
    let flux: [Float]
    private let bins: Int
    private let frame: Int
    private let firstBin: Int
    private let binHz: Double
    /// Magnitudes of the band's bins, one row per step.
    private let magnitudes: [Float]

    init?(samples: [Float], rate: Double, hop: Int, frame: Int, log2Frame: Int, lowHz: Double, highHz: Double, compression: Float) {
        let binHz = rate / Double(frame)
        let first = max(1, Int((lowHz / binHz).rounded(.up))), last = min(frame / 2 - 1, Int(highHz / binHz))
        guard first < last, let fft = vDSP.FFT(log2n: vDSP_Length(log2Frame), radix: .radix2, ofType: DSPSplitComplex.self) else { return nil }
        let bins = last - first + 1, steps = (samples.count - frame) / hop + 1
        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: frame, isHalfWindow: false)
        var magnitudes = [Float](repeating: 0, count: bins * steps)
        var flux = [Float](repeating: 0, count: steps)
        var windowed = [Float](repeating: 0, count: frame)
        var real = [Float](repeating: 0, count: frame / 2), imaginary = real, outReal = real, outImaginary = real
        var magnitude = real
        var previous = [Float](repeating: 0, count: bins), current = previous
        for step in 0..<steps {
            vDSP.multiply(samples[(step * hop)..<(step * hop + frame)], window, result: &windowed)
            real.withUnsafeMutableBufferPointer { r in
                imaginary.withUnsafeMutableBufferPointer { i in
                    outReal.withUnsafeMutableBufferPointer { outR in
                        outImaginary.withUnsafeMutableBufferPointer { outI in
                            var input = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                            var output = DSPSplitComplex(realp: outR.baseAddress!, imagp: outI.baseAddress!)
                            windowed.withUnsafeBytes { bytes in
                                vDSP_ctoz(bytes.bindMemory(to: DSPComplex.self).baseAddress!, 2, &input, 1, vDSP_Length(frame / 2))
                            }
                            fft.forward(input: input, output: &output)
                            vDSP_zvabs(&output, 1, &magnitude, 1, vDSP_Length(frame / 2))
                        }
                    }
                }
            }
            for bin in 0..<bins {
                // The packed real transform is twice the mathematical one.
                let value = magnitude[first + bin] / 2
                magnitudes[step * bins + bin] = value
                current[bin] = 1 + compression * value
            }
            vForce.log(current, result: &current)
            if step > 0 {
                var rise: Float = 0
                for bin in 0..<bins { rise += max(0, current[bin] - previous[bin]) }
                flux[step] = rise / Float(bins)
            }
            swap(&previous, &current)
        }
        self.flux = flux; self.bins = bins; self.frame = frame; firstBin = first; self.binHz = binHz; self.magnitudes = magnitudes
    }

    private func row(_ step: Int) -> ArraySlice<Float> { magnitudes[(step * bins)..<((step + 1) * bins)] }

    /// The loudest step in the analysis frame that starts at `step`: the whole click is inside it by then.
    func loudestFrame(from step: Int) -> Int {
        (step..<min(step + 5, flux.count)).max { vDSP.sumOfSquares(row($0)) < vDSP.sumOfSquares(row($1)) } ?? step
    }

    /// The band's mean power against a full-scale tone's peak in the same windowed frame (a quarter of its length).
    func levelDB(_ step: Int) -> Double {
        10 * log10(max(1e-12, Double(vDSP.sumOfSquares(row(step))) / Double(bins))) - 20 * log10(Double(frame) / 4)
    }

    func brightness(_ step: Int) -> Double {
        var weighted = 0.0, total = 0.0
        for (offset, value) in row(step).enumerated() {
            let power = Double(value) * Double(value)
            weighted += power * Double(firstBin + offset) * binHz
            total += power
        }
        return total > 0 ? weighted / total : 0
    }
}
