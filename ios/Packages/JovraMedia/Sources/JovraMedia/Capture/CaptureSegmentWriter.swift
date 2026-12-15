@preconcurrency import AVFoundation
import Foundation
import UniformTypeIdentifiers
import JovraCore
import Darwin

/// Owns the real encoder. Its delegate receives completed fMP4 container fragments; confirmed time only
/// advances after writing and synchronizing those bytes, never merely after append(sampleBuffer) succeeds.
final class CaptureSegmentWriter: NSObject, AVAssetWriterDelegate, @unchecked Sendable {
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let audio: AVAssetWriterInput?
    private let handle: FileHandle
    private let mediaURL: URL
    private let journal: CaptureJournal
    private let segment: SessionSegment
    private let sessionStart: CMTime
    private let frameRate: RecordedFrameRate
    private let lock = NSLock()
    private var failure: (any Error)?
    private var durableDuration = CMTime.zero
    private var reportOrigin: CMTime?
    private var lastVideoEnd = CMTime.zero
    private var bytes = 0
    private var missingOutput = false

    /// A failed journal checkpoint can leave a complete movie. Never promote an
    /// encoder failure, a short write or a decodable prefix after lost output.
    var completedOutputBytes: Int? {
        lock.withLock { writer.status == .completed && !missingOutput && bytes > 0 ? bytes : nil }
    }

    init(url: URL, segment: SessionSegment, preset: CapturePreset, format: CaptureSourceFormat,
         sessionStart: CMTime, journal: CaptureJournal, startWriting: (AVAssetWriter) -> Bool) throws {
        self.mediaURL = url
        self.segment = segment; self.journal = journal; self.sessionStart = sessionStart; self.frameRate = format.frameRate
        let directory = url.deletingLastPathComponent()
        let createdDirectory = !FileManager.default.fileExists(atPath: directory.path)
        try DurableDirectory.create(at: directory)
        if createdDirectory {
            var directory = directory
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
        }
        // Own this attempt exclusively. A failed encoder start must never strand an empty
        // file at the path Resume will reuse, or delete an existing or replaced original.
        let descriptor = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw CaptureError.storageUnavailable }
        let opened = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        handle = opened
        var started = false
        defer {
            if !started {
                var file = stat(), path = stat()
                if fstat(opened.fileDescriptor, &file) == 0, file.st_size == 0,
                   lstat(url.path, &path) == 0, file.st_dev == path.st_dev, file.st_ino == path.st_ino,
                   unlink(url.path) == 0 {
                    try? DurableDirectory.synchronize(directory)
                }
            }
        }
        writer = AVAssetWriter(contentType: .mpeg4Movie)
        writer.outputFileTypeProfile = .mpeg4AppleHLS
        writer.preferredOutputSegmentInterval = CMTime(value: 2, timescale: 1)
        writer.initialSegmentStartTime = .zero
        video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: format.width, AVVideoHeightKey: format.height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: preset.bitRate,
                AVVideoMaxKeyFrameIntervalDurationKey: 2, AVVideoAllowFrameReorderingKey: false]
        ])
        video.expectsMediaDataInRealTime = true
        if format.hasAudio {
            audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: format.channels, AVEncoderBitRateKey: 96_000])
            audio?.expectsMediaDataInRealTime = true
        } else { audio = nil }
        super.init()
        writer.delegate = self
        guard writer.canAdd(video) else { throw CaptureError.unsupportedPreset }
        writer.add(video)
        if let audio { guard writer.canAdd(audio) else { throw CaptureError.unsupportedPreset }; writer.add(audio) }
        guard startWriting(writer) else { throw CaptureError.writerFailed(String(describing: writer.error)) }
        started = true
        writer.startSession(atSourceTime: .zero)
    }
    // Session metadata uses the stored millisecond origin. The encoder keeps exact sample timing.
    var sessionVideoEnd: CMTime {
        CMTimeAdd(CMTime(value: Int64(segment.startMs), timescale: 1000), lastVideoEnd)
    }
    func append(_ sample: CaptureSample) throws {
        if let failure = lock.withLock({ failure }) { throw failure }
        let input = sample.mediaType == .video ? video : audio
        guard let input else { return }
        let deadline = Date().addingTimeInterval(5)
        while !input.isReadyForMoreMediaData {
            if writer.status != .writing { throw CaptureError.writerFailed(writer.error?.localizedDescription ?? "writer stopped") }
            guard Date() < deadline else { throw CaptureError.backPressureTimeout }
            Thread.sleep(forTimeInterval: 0.001)
        }
        let local = try retimeCaptureSample(sample.buffer, offset: CMTimeMultiplyByFloat64(sessionStart, multiplier: -1))
        guard input.append(local) else { throw CaptureError.writerFailed(writer.error?.localizedDescription ?? "append") }
        if sample.mediaType == .video {
            lastVideoEnd = captureVideoEnd(local, frameRate: frameRate)
        }
    }
    func finish() async throws {
        if lastVideoEnd.isNumeric, CMTimeCompare(lastVideoEnd, .zero) > 0 { writer.endSession(atSourceTime: lastVideoEnd) }
        video.markAsFinished(); audio?.markAsFinished()
        await withCheckedContinuation { continuation in writer.finishWriting { continuation.resume() } }
        try lock.withLock {
            if let failure { throw failure }
            guard writer.status == .completed else { throw CaptureError.writerFailed(writer.error?.localizedDescription ?? "finishWriting") }
            try synchronizeMediaLocation()
        }
    }
    /// Crash emulation: stop at whatever fragments are already synchronized, as a killed process would. No
    /// trailing fragment, no finish, no further journal checkpoint.
    func abandon() {
        lock.withLock { if failure == nil { failure = CaptureError.writerFailed("abandoned") } }
        writer.cancelWriting()
        lock.withLock { try? handle.close() }
    }
    /// An orphaned descriptor is not durable media at the path promised by the journal.
    func synchronizeMediaLocation() throws {
        try handle.synchronize()
        var declared = stat(), opened = stat()
        guard lstat(mediaURL.path, &declared) == 0, fstat(handle.fileDescriptor, &opened) == 0 else {
            throw CaptureError.storageUnavailable
        }
        guard declared.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              declared.st_dev == opened.st_dev, declared.st_ino == opened.st_ino else {
            throw CaptureError.storageUnavailable
        }
        try DurableDirectory.synchronize(mediaURL.deletingLastPathComponent())
    }
    func assetWriter(_ writer: AVAssetWriter, didOutputSegmentData segmentData: Data,
                     segmentType: AVAssetSegmentType, segmentReport: AVAssetSegmentReport?) {
        lock.withLock {
            guard failure == nil else { missingOutput = true; return }
            do {
                try handle.write(contentsOf: segmentData)
                bytes += segmentData.count
            } catch {
                missingOutput = true
                failure = error
                return
            }
            do {
                try synchronizeMediaLocation()
                if let report = segmentReport?.trackReports.first(where: { $0.mediaType == .video }),
                   report.earliestPresentationTimeStamp.isNumeric, report.duration.isNumeric {
                    if reportOrigin == nil { reportOrigin = report.earliestPresentationTimeStamp }
                    let end = CMTimeSubtract(CMTimeAdd(report.earliestPresentationTimeStamp, report.duration), reportOrigin!)
                    if CMTimeCompare(end, durableDuration) > 0 { durableDuration = end }
                }
                if CMTimeCompare(durableDuration, .zero) > 0 {
                    // Use the same millisecond origin as close-time verification. The retiming
                    // origin itself remains exact so the first encoded picture is always at zero.
                    let confirmed = CMTimeAdd(CMTime(value: Int64(segment.startMs), timescale: 1000), durableDuration)
                    try journal.confirmDurableMedia(segmentID: segment.id,
                        segmentDurationMs: Int(durableDuration.convertScale(1000, method: .roundHalfAwayFromZero).value),
                        sessionTime: MediaTime(value: confirmed.value, timescale: confirmed.timescale), bytes: bytes)
                }
            } catch { failure = error }
        }
    }
}

func retimeCaptureSample(_ sample: CMSampleBuffer, offset: CMTime, duration: CMTime? = nil) throws -> CMSampleBuffer {
    var count = 0
    guard CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count) == noErr else {
        throw CaptureError.sourceFailed("sample timing")
    }
    var times = Array(repeating: CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .invalid, decodeTimeStamp: .invalid), count: count)
    guard CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: count, arrayToFill: &times, entriesNeededOut: &count) == noErr else {
        throw CaptureError.sourceFailed("sample timing")
    }
    for index in times.indices {
        times[index].presentationTimeStamp = CMTimeAdd(times[index].presentationTimeStamp, offset)
        if times[index].decodeTimeStamp.isNumeric { times[index].decodeTimeStamp = CMTimeAdd(times[index].decodeTimeStamp, offset) }
        if let duration { times[index].duration = duration }
    }
    var result: CMSampleBuffer?
    guard CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: sample,
        sampleTimingEntryCount: count, sampleTimingArray: &times, sampleBufferOut: &result) == noErr, let result else {
        throw CaptureError.sourceFailed("retime sample")
    }
    return result
}

func captureVideoEnd(_ sample: CMSampleBuffer, frameRate: RecordedFrameRate) -> CMTime {
    let stated = CMSampleBufferGetDuration(sample)
    let duration = stated.isNumeric && CMTimeCompare(stated, .zero) > 0
        ? stated : CMTime(value: Int64(frameRate.den), timescale: Int32(frameRate.num))
    return CMTimeAdd(CMSampleBufferGetPresentationTimeStamp(sample), duration)
}
