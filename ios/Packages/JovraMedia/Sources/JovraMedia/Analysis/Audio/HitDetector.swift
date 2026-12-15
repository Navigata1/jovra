import Foundation

/// Audio hit detection (capability `audio.hitDetection`): the sounds in a recording that are probably racket
/// contacts. It works on the phone, from the recording's own sound. Every result is an estimate the player reviews.
///
/// A long recording is read in windows. Each window also reads a little sound on either side, and keeps only the
/// sounds that start inside it, so at 48 kHz the result is the same as reading the whole recording at once. At other
/// rates a sound near a window's edge can be timed up to a few milliseconds differently.
///
/// Times are when the sound reached the microphone. Sound takes up to about 0.09 s to cross a court; correcting
/// for that needs the court calibration and is not done here.
public enum HitDetector {
    public static let capabilityID = "audio.hitDetection"
    /// The method version. Any change that can move a result changes it, so saved results are made again.
    public static let version = "1.0.0"
    public static let windowMs = 30_000
    /// Extra sound read on each side of a window: the threshold's surroundings and then some.
    public static let contextMs = 1_000

    /// The window `startMs..<endMs` with its context, kept inside the segment that holds it.
    public static func rangeToRead(startMs: Int, endMs: Int, segmentStartMs: Int, segmentEndMs: Int) -> Range<Int> {
        let from = max(segmentStartMs, startMs - contextMs)
        return from..<max(from, min(segmentEndMs, endMs + contextMs))
    }

    /// The sounds that start inside `startMs..<endMs`. `samples` are mono and start at `samplesStartMs`.
    public static func onsets(startMs: Int, endMs: Int, samples: [Float], rate: Double, samplesStartMs: Int) -> [SoundOnset] {
        SoundOnsetDetector().onsets(in: samples, rate: rate, startUs: Int64(samplesStartMs) * 1_000)
            .filter { $0.timeUs >= Int64(startMs) * 1_000 && $0.timeUs < Int64(endMs) * 1_000 }
    }

    /// The probable hits among a whole recording's sounds.
    public static func hits(among onsets: [SoundOnset]) -> [SoundOnset] {
        HitSelector().hits(among: onsets)
    }
}
