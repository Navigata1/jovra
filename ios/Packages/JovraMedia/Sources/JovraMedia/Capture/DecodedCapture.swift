@preconcurrency import AVFoundation
import Foundation

public struct DecodedCapture: Sendable {
    public let videoFrames: Int
    public let duration: CMTime
}
/// Read every video frame, not the asset's declared duration, before claiming a segment is playable.
public func decodeCaptureToEnd(_ url: URL) async throws -> DecodedCapture {
    let asset = AVURLAsset(url: url)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw CaptureError.noVideo }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
    reader.add(output)
    guard reader.startReading() else { throw CaptureError.decodeFailed(reader.error?.localizedDescription ?? "startReading") }
    defer { if reader.status == .reading { reader.cancelReading() } }
    var count = 0, end = CMTime.zero, previous: CMTime?, lastStep = CMTime.invalid
    while let sample = output.copyNextSampleBuffer() {
        try Task.checkCancellation()
        guard CMSampleBufferGetImageBuffer(sample) != nil else { throw CaptureError.decodeFailed("missing decoded image") }
        count += 1
        let pts = CMSampleBufferGetPresentationTimeStamp(sample)
        let duration = CMSampleBufferGetDuration(sample)
        if duration.isNumeric, CMTimeCompare(duration, .zero) > 0 { lastStep = duration }
        else if let previous { lastStep = CMTimeSubtract(pts, previous) }
        end = pts; previous = pts
    }
    guard count > 0, reader.status == .completed else { throw CaptureError.decodeFailed(reader.error?.localizedDescription ?? "incomplete segment") }
    // A one-frame export can present only part of an encoded sample. Its
    // decoded buffer has no duration or next PTS. Use the media edit only
    // when the encoded sample covers its entire source interval.
    if count == 1, !lastStep.isNumeric || CMTimeCompare(lastStep, .zero) <= 0,
       let sample = track.makeSampleCursorAtFirstSampleInDecodeOrder() {
        let edits = try await track.load(.segments).filter { !$0.isEmpty }
        if edits.count == 1, let edit = edits.first?.timeMapping {
            let encoded = CMTimeRange(start: sample.presentationTimeStamp, duration: sample.currentSampleDuration)
            if encoded.isValid, encoded.duration.isNumeric, edit.source.isValid, edit.target.isValid,
               CMTimeCompare(edit.target.start, end) == 0, CMTimeRangeContainsTimeRange(encoded, otherRange: edit.source) {
                lastStep = edit.target.duration
            }
        }
    }
    guard lastStep.isNumeric, CMTimeCompare(lastStep, .zero) > 0 else { throw CaptureError.decodeFailed("missing frame duration") }
    return DecodedCapture(videoFrames: count, duration: CMTimeAdd(end, lastStep))
}
