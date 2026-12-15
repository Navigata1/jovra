import Foundation

/// A made-up court recording for detector tests: a steady seeded hiss plus short decaying clicks at exact times.
struct CourtSound {
    struct Click {
        var at: Double
        var amplitude: Double = 0.6
        var hertz: Double = 2_500
        var decay: Double = 0.002
    }

    var rate: Double = 48_000
    var seconds: Double
    var clicks: [Click]
    var hiss: Double = 0.002
    var seed: UInt64 = 7

    var samples: [Float] {
        var state = seed
        // SplitMix64: the same numbers on every machine.
        func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53) * 2 - 1
        }
        var out = (0..<Int(seconds * rate)).map { _ in Float(next() * hiss) }
        for click in clicks {
            let start = Int((click.at * rate).rounded())
            for n in 0..<Int(click.decay * 8 * rate) where out.indices.contains(start + n) {
                let t = Double(n) / rate
                out[start + n] += Float(click.amplitude * exp(-t / click.decay) * sin(2 * .pi * click.hertz * t))
            }
        }
        return out
    }
}
