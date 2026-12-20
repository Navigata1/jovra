@preconcurrency import AVFoundation
import Foundation
import JovraCore

public enum ShortGOPProxyError: Error, Equatable, Sendable {
    case noVideo, readFailed, writeFailed, frameCountMismatch(expected: Int, written: Int)
}

/// An intra-only (every frame a sync frame) H.264 copy of a recording's video, used only for backward frame
/// steps. It holds the whole clip or a window of it (`frames`); frame `firstFrame + n` of the original is the
/// proxy's frame n. The original is never modified; the proxy lives in the caller's proxy folder and can be deleted.
public struct ShortGOPProxy: Sendable {
    public let url: URL
    public let frameCount: Int
    /// The original's frame shown by the proxy's first frame: 0 for a whole-clip proxy.
    public let firstFrame: Int

    public var frames: ClosedRange<Int> { firstFrame...(firstFrame + frameCount - 1) }
    public func covers(_ frame: Int) -> Bool { frames.contains(frame) }

    init(url: URL, frameCount: Int, firstFrame: Int = 0) {
        self.url = url
        self.frameCount = frameCount
        self.firstFrame = firstFrame
    }

    /// Longest side of the proxy; smaller sources keep their size.
    public static let maximumDimension = 1280

    /// Builds a distinct proxy beside `directory`'s other files and publishes it without replacing a file.
    /// The caller supplies an existing private directory on the same clone-capable local filesystem.
    /// There is no cross-volume copy fallback. The caller owns its cache lifecycle.
    public static func build(from source: URL, into directory: URL, frameRate: FrameRate) async throws -> ShortGOPProxy {
        let staged = try await encode(from: source, into: directory, frameRate: frameRate)
        return try await staged.publish()
    }

    /// A complete encode that has retired its private writer name and holds only the file descriptor.
    struct Staged: Sendable {
        let movie: ProxyMovie
        let receiver: ProxyDirectory
        let finalName: String
        let frameCount: Int
        var firstFrame = 0
        var retiredWriter: URL { movie.retiredWriter }
        var final: URL { receiver.url.appendingPathComponent(finalName) }

        func commit(expectedFrameCount: Int? = nil) throws -> ProxyMovie.Commit {
            if let expectedFrameCount, frameCount != expectedFrameCount {
                throw ShortGOPProxyError.frameCountMismatch(expected: expectedFrameCount, written: frameCount)
            }
            try Task.checkCancellation()
            return try movie.commit(to: receiver, as: finalName)
        }

        func publish(expectedFrameCount: Int? = nil) async throws -> ShortGOPProxy {
            let publication = try commit(expectedFrameCount: expectedFrameCount)
            let verified = try await publication.verified()
            return try withExtendedLifetime(verified) {
                ShortGOPProxy(url: try verified.acknowledge(), frameCount: frameCount, firstFrame: firstFrame)
            }
        }
    }

    /// Encodes the whole clip, or only `frames` (original frame indices on the clip's video clock) when given.
    /// A window must come out complete and contiguous, or the encode fails. `name` replaces the unique default.
    static func encode(from source: URL, into directory: URL, frameRate: FrameRate,
                       savedRotation: SessionSegmentRotationDegrees? = nil,
                       frames window: ClosedRange<Int>? = nil, name: String? = nil,
                       afterFirstFrame: (@Sendable () async -> Void)? = nil) async throws -> Staged {
        try Task.checkCancellation()
        let receiver = try ProxyDirectory(directory)
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ShortGOPProxyError.noVideo }
        let (naturalSize, transform, timeScale) = try await track.load(.naturalSize, .preferredTransform, .naturalTimeScale)
        let longest = max(naturalSize.width, naturalSize.height)
        let scale = longest > CGFloat(maximumDimension) ? CGFloat(maximumDimension) / longest : 1
        // Even dimensions for 4:2:0.
        let width = Int((naturalSize.width * scale / 2).rounded()) * 2
        let height = Int((naturalSize.height * scale / 2).rounded()) * 2

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw ShortGOPProxyError.readFailed }
        reader.add(output)
        // Frame indices count from the first video frame, as PlaybackController's clock does.
        var videoStart = CMTime.zero
        if let window {
            let (range, edits) = try await track.load(.timeRange, .segments)
            videoStart = edits.first(where: { !$0.isEmpty })?.timeMapping.target.start ?? range.start
            if !videoStart.isNumeric { videoStart = .zero }
            // One frame of margin either side; the sample filter below keeps exactly the window.
            let first = CMTimeAdd(videoStart, CMTime(frame: max(0, window.lowerBound - 1), at: frameRate))
            let end = CMTimeAdd(videoStart, CMTime(frame: window.upperBound + 2, at: frameRate))
            reader.timeRange = CMTimeRange(start: first, end: end)
        }

        let job = "JOVRA-Proxy-" + UUID().uuidString
        // AVAssetWriter needs a URL. The stage is exclusive and kept inside the OS-provided
        // process-private temp namespace. Other same-user code must not mutate that namespace.
        let temporary = try ProxyDirectory(FileManager.default.temporaryDirectory)
        let scratch = try temporary.privateChild(job)
        let movie = "encoded.mov"
        // A failed writer can leave an unbound file. Leave it protected for system temp cleanup.
        defer { temporary.discardPrivateChild(scratch) }
        try scratch.verify()
        let writer = try AVAssetWriter(outputURL: scratch.url.appendingPathComponent(movie), fileType: .mov)
        let fps = max(1, Int(frameRate.framesPerSecond.rounded()))
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspect,
            AVVideoCompressionPropertiesKey: [
                AVVideoMaxKeyFrameIntervalKey: 1,
                AVVideoAllowFrameReorderingKey: false,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoAverageBitRateKey: width * height * 6,
            ] as [String: Any],
        ])
        input.expectsMediaDataInRealTime = false
        input.transform = savedRotation.map {
            ImportRotation.displayTransform(transform, size: CGSize(width: width, height: height), saved: $0)
        } ?? transform
        // Keep the original's clock: a coarser movie timescale (AVFoundation's default is 600) rounds 240 fps
        // frame times onto the previous frame, so the proxy's frame N would decode as N-1.
        let clock = timeScale > 0 ? timeScale : CMTimeScale(frameRate.frames)
        input.mediaTimeScale = clock
        writer.movieTimeScale = clock
        guard writer.canAdd(input) else { throw ShortGOPProxyError.writeFailed }
        writer.add(input)

        try Task.checkCancellation()
        try scratch.verify()
        guard reader.startReading(), writer.startWriting() else {
            if reader.status == .reading { reader.cancelReading() }
            throw reader.status == .failed ? ShortGOPProxyError.readFailed : ShortGOPProxyError.writeFailed
        }
        var written = 0
        var started = false
        do {
            while let sample = output.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard CMSampleBufferGetImageBuffer(sample) != nil else { continue }
                if let window {
                    let index = CMTimeSubtract(CMSampleBufferGetPresentationTimeStamp(sample), videoStart).frameIndex(at: frameRate)
                    if index < window.lowerBound { continue }
                    if index > window.upperBound { break }
                    // Frame n of the proxy must be frame firstFrame + n of the original, with nothing skipped.
                    guard index == window.lowerBound + written else {
                        throw ShortGOPProxyError.frameCountMismatch(expected: window.lowerBound + written, written: index)
                    }
                }
                if !started {
                    writer.startSession(atSourceTime: CMSampleBufferGetPresentationTimeStamp(sample))
                    started = true
                }
                while !input.isReadyForMoreMediaData {
                    try Task.checkCancellation()
                    guard writer.status == .writing else { throw ShortGOPProxyError.writeFailed }
                    try await Task.sleep(for: .milliseconds(1))
                }
                guard input.append(sample) else { throw ShortGOPProxyError.writeFailed }
                written += 1
                if written == 1, let afterFirstFrame { await afterFirstFrame() }
            }
            if let window {
                guard written == window.count else {
                    throw ShortGOPProxyError.frameCountMismatch(expected: window.count, written: written)
                }
                // The window ends before the clip does: stop reading the rest.
                if reader.status == .reading { reader.cancelReading() }
            } else {
                guard reader.status == .completed else { throw ShortGOPProxyError.readFailed }
            }
            input.markAsFinished()
            await writer.finishWriting()
            guard writer.status == .completed else { throw ShortGOPProxyError.writeFailed }
        } catch {
            if reader.status == .reading { reader.cancelReading() }
            if writer.status == .writing { writer.cancelWriting() }
            throw error
        }
        let sealedMovie = try ProxyMovie(retiring: movie, in: scratch)
        try Task.checkCancellation()
        return Staged(movie: sealedMovie, receiver: receiver, finalName: name ?? "\(job).proxy.mov", frameCount: written,
                      firstFrame: window?.lowerBound ?? 0)
    }
}

/// Decodes exact frames from a short-GOP proxy. Backward steps on a long-GOP original decode every frame
/// since the previous sync frame; on the proxy each frame decodes alone.
public actor ProxyBackwardStepper {
    public let proxy: ShortGOPProxy
    private let playback: FramePlayback
    private let rate: FrameRate

    public init(proxy: ShortGOPProxy, frameRate: FrameRate) throws {
        self.proxy = proxy
        rate = frameRate
        playback = try FramePlayback(url: proxy.url, rate: frameRate, frameCount: proxy.frameCount)
    }

    /// Builds the proxy for `original` and checks it holds `expectedFrameCount` frames when one is given.
    public static func prepare(original: URL, frameRate: FrameRate, proxyDirectory: URL,
                               expectedFrameCount: Int? = nil) async throws -> ProxyBackwardStepper {
        let staged = try await ShortGOPProxy.encode(from: original, into: proxyDirectory, frameRate: frameRate)
        let proxy = try await staged.publish(expectedFrameCount: expectedFrameCount)
        return try ProxyBackwardStepper(proxy: proxy, frameRate: frameRate)
    }

    /// Opens a proxy published earlier (a later Replay open) once its movie holds exactly the frames its name says.
    static func adopt(_ proxy: ShortGOPProxy, frameRate: FrameRate) async throws -> ProxyBackwardStepper {
        let asset = AVURLAsset(url: proxy.url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ShortGOPProxyError.noVideo }
        let duration = try await track.load(.timeRange).duration
        let frames = duration.isNumeric && duration.value > 0 ? Int((duration.seconds * frameRate.framesPerSecond).rounded()) : 0
        guard frames == proxy.frameCount else {
            throw ShortGOPProxyError.frameCountMismatch(expected: proxy.frameCount, written: frames)
        }
        return try ProxyBackwardStepper(proxy: proxy, frameRate: frameRate)
    }

    /// The decoded proxy frame for the original's frame `index`, verified to be that frame (FramePlayback refuses a
    /// mismatch). A frame outside the proxy's window is `outOfRange`.
    public func frame(at index: Int) async throws -> PlaybackFrame {
        guard proxy.covers(index) else { throw FramePlaybackError.outOfRange }
        let local = try await playback.frame(at: index - proxy.firstFrame)
        guard proxy.firstFrame > 0 else { return local }
        return PlaybackFrame(image: local.image, index: index,
                             time: CMTimeAdd(local.time, CMTime(frame: proxy.firstFrame, at: rate)))
    }
}
