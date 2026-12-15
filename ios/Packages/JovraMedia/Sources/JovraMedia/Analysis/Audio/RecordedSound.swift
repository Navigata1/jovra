@preconcurrency import AVFoundation
import Foundation

public enum RecordedSoundError: Error, Equatable, Sendable {
    /// The file's sound could not be decoded.
    case unreadable(String)
}

/// The sound of one media file as mono samples, read a range at a time so a long recording never fills memory.
public struct RecordedSound: Sendable {
    public let url: URL
    public let rate: Double
    public let durationMs: Int

    /// Nil when the file has no sound.
    public static func open(_ url: URL) async throws -> RecordedSound? {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return nil }
        let format = try await track.load(.formatDescriptions).first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
        guard let rate = format?.mSampleRate, rate > 0 else { return nil }
        let duration = try await asset.load(.duration).seconds
        return RecordedSound(url: url, rate: rate, durationMs: duration.isFinite ? Int((duration * 1_000).rounded()) : 0)
    }

    /// Every sample of `range` (milliseconds). Time the file has no sound for is silence, so a sample's place in
    /// the result is always its time.
    public func samples(in range: Range<Int>) async throws -> [Float] {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return [] }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false, AVNumberOfChannelsKey: 1, AVSampleRateKey: rate,
        ])
        reader.add(output)
        reader.timeRange = CMTimeRange(start: CMTime(value: CMTimeValue(range.lowerBound), timescale: 1_000),
                                       end: CMTime(value: CMTimeValue(range.upperBound), timescale: 1_000))
        guard reader.startReading() else { throw RecordedSoundError.unreadable(String(describing: reader.error)) }
        let first = Int((Double(range.lowerBound) / 1_000 * rate).rounded())
        var samples = [Float](repeating: 0, count: Int((Double(range.count) / 1_000 * rate).rounded()))
        while let buffer = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            var chunk = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size)
            let status = chunk.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
            }
            guard status == kCMBlockBufferNoErr, !chunk.isEmpty else { continue }
            let start = Int((buffer.presentationTimeStamp.seconds * rate).rounded()) - first
            for offset in max(0, -start)..<max(max(0, -start), min(chunk.count, samples.count - start)) { samples[start + offset] = chunk[offset] }
        }
        if reader.status == .failed { throw RecordedSoundError.unreadable(String(describing: reader.error)) }
        return samples
    }
}

extension HitDetector {
    /// The sudden sounds in a media file, read window by window. Nil when the file has no sound.
    public static func onsets(in url: URL) async throws -> [SoundOnset]? {
        guard let sound = try await RecordedSound.open(url) else { return nil }
        var found: [SoundOnset] = []
        for start in stride(from: 0, to: sound.durationMs, by: windowMs) {
            let end = min(start + windowMs, sound.durationMs)
            let read = rangeToRead(startMs: start, endMs: end, segmentStartMs: 0, segmentEndMs: sound.durationMs)
            found += onsets(startMs: start, endMs: end, samples: try await sound.samples(in: read), rate: sound.rate,
                            samplesStartMs: read.lowerBound)
        }
        return found
    }
}
