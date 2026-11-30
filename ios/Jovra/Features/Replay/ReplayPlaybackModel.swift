import AVFoundation
import Foundation
import JovraCore
import JovraMedia
import Observation

/// Opens the session's video on T14's frame-accurate `PlaybackController`: the player's own segment files, or the
/// bundled synthetic sample video for a demo session (D8). Session time and video frames convert through the
/// opened segment's start, so the points on the timeline line up with the picture.
@MainActor @Observable
final class ReplayPlaybackModel {
    enum State: Equatable {
        case loading
        case ready
        /// No finalized segment covers this time; no cause is inferred for an unlisted interval.
        case gap
        case cancelled
        /// No local original. `archived` when the session says its original lives only in the archive.
        case missing(archived: Bool)
        /// The file is here but cannot be played (no video, variable frame rate, unreadable).
        case failed
        /// The session itself could not be read.
        case sessionUnavailable
    }

    private(set) var document: SessionDocument?
    private(set) var controller: PlaybackController?
    /// Plain playback for a source the frame-accurate player refuses (a variable-frame-rate import): the video stays
    /// viewable (hard rule 3), without exact frame stepping.
    private(set) var fallbackPlayer: AVPlayer?
    /// The fallback player's playhead, in milliseconds of the opened file.
    private(set) var fallbackTimeMs = 0
    @ObservationIgnored private var fallbackObserver: Any?
    private(set) var state: State = .loading
    private(set) var selectedSegmentID: String?
    /// The media has a caption (legible) track: CC appears in the "•••" menu only then (user story 165).
    private(set) var hasCaptionTrack = false
    /// Session milliseconds at the opened video's first frame.
    private(set) var sessionOffsetMs = 0
    @ObservationIgnored private var library: LocalCaptureLibrary?
    @ObservationIgnored private var session: SessionID?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var seekGeneration = UUID()
    private var gapTimeMs = 0
    @ObservationIgnored private let sampleMedia: SampleMediaCatalog?
    @ObservationIgnored private let openController: @MainActor (URL, URL?) async throws -> PlaybackController

    init(sampleMedia: SampleMediaCatalog? = ReplayPlaybackModel.bundledSampleMedia(),
         openController: @escaping @MainActor (URL, URL?) async throws -> PlaybackController = {
             try await PlaybackController.open(url: $0, proxyDirectory: $1)
         }) {
        self.sampleMedia = sampleMedia
        self.openController = openController
    }

    var segments: [SessionSegment] { document?.recording.segments.filter(\.finalized).sorted { $0.index < $1.index } ?? [] }
    var isSample: Bool { document?.sample != nil }
    var isWorking: Bool { state == .loading }

    /// The whole recording clock, independent of which playable file is selected.
    var sessionDurationMs: Int? {
        document?.recording.durationMs ?? segments.map { $0.startMs + $0.durationMs }.max()
    }

    func open(library: LocalCaptureLibrary, session: SessionID) async {
        close()
        self.library = library
        self.session = session
        let token = generation
        do {
            let loaded = try await library.load(session)
            try Task.checkCancellation()
            guard generation == token else { return }
            document = loaded
            if let first = segments.first, loaded.recording.mediaAvailable {
                await selectSegment(first.id)
            } else if let sample = sampleURL(for: loaded) {
                await openVideo(sample.url, offsetMs: sample.offsetMs, token: token)
            } else {
                // Archive-only detection reviewed in draft #476: older documents may declare archive-only storage
                // without an Original facet.
                let archived = loaded.original.map { $0.state == .archiveOnly } ?? (loaded.storage.originals == .archivedOnly)
                state = .missing(archived: archived)
            }
        } catch {
            guard generation == token else { return }
            state = Task.isCancelled ? .cancelled : .sessionUnavailable
        }
    }

    func selectSegment(_ id: String) async {
        seekGeneration = UUID()
        await openSegment(id)
    }

    private func openSegment(_ id: String) async {
        guard !Task.isCancelled else { return }
        guard let library, let session, let segment = segments.first(where: { $0.id == id }) else { return }
        guard document?.recording.mediaAvailable == true else { return }
        generation = UUID()
        let token = generation
        controller?.close()
        controller = nil
        closeFallback()
        selectedSegmentID = id
        state = .loading
        do {
            let url = try await library.fileURL(session, relativePath: segment.file.path)
            guard generation == token else { return }
            guard !Task.isCancelled else { state = .cancelled; return }
            await openVideo(url, offsetMs: segment.startMs, token: token)
        } catch {
            guard generation == token else { return }
            state = Task.isCancelled ? .cancelled : .missing(archived: false)
        }
    }

    private func openVideo(_ url: URL, offsetMs: Int, token: UUID) async {
        state = .loading
        do {
            let proxies = try? FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let opened = try await openController(url, proxies)
            guard generation == token else { opened.close(); return }
            guard !Task.isCancelled else { opened.close(); state = .cancelled; return }
            controller = opened
            sessionOffsetMs = offsetMs
            state = .ready
            let captions = await ReplayCaptions.hasCaptionTrack(url)
            guard generation == token else { return }
            hasCaptionTrack = captions
        } catch {
            guard generation == token else { return }
            guard !Task.isCancelled, !(error is CancellationError) else { state = .cancelled; return }
            switch error as? PlaybackOpenError {
            case .missingFile: state = .missing(archived: false)
            case .variableFrameRate: openFallback(url, offsetMs: offsetMs)
            default: state = .failed
            }
        }
    }

    private func openFallback(_ url: URL, offsetMs: Int) {
        let token = generation
        let player = AVPlayer(url: url)
        player.actionAtItemEnd = .pause
        fallbackObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard time.isNumeric, self?.generation == token else { return }
                self?.fallbackTimeMs = Int((time.seconds * 1_000).rounded())
            }
        }
        fallbackPlayer = player
        sessionOffsetMs = offsetMs
        state = .ready
    }

    /// The fallback file's length in milliseconds, once known.
    var fallbackDurationMs: Int? {
        guard let duration = fallbackPlayer?.currentItem?.duration, duration.isNumeric else { return nil }
        return Int((duration.seconds * 1_000).rounded())
    }

    func seekFallback(toSessionMs time: Int) {
        guard let fallbackPlayer else { return }
        let local = max(0, time - sessionOffsetMs)
        fallbackPlayer.seek(to: CMTime(value: Int64(local), timescale: 1_000), toleranceBefore: .zero, toleranceAfter: .zero)
        fallbackTimeMs = local
    }

    // MARK: Session time

    func sessionMs(atFrame frame: Int) -> Int {
        guard let controller else { return sessionOffsetMs }
        return sessionOffsetMs + Int((controller.frameRate.seconds(atFrame: frame) * 1_000).rounded())
    }

    /// The frame showing a session time, clamped into the opened video; nil when the time is outside it.
    func frame(atSessionMs time: Int) -> Int? {
        guard let controller else { return nil }
        let local = time - sessionOffsetMs
        guard local >= 0 else { return nil }
        let frame = controller.frameRate.frame(atSeconds: Double(local) / 1_000)
        return frame < controller.frameCount ? frame : nil
    }

    var currentSessionMs: Int {
        if state == .gap { return gapTimeMs }
        if fallbackPlayer != nil { return sessionOffsetMs + fallbackTimeMs }
        return sessionMs(atFrame: controller?.currentFrame ?? 0)
    }

    func seek(toSessionMs time: Int) async {
        guard !Task.isCancelled else { return }
        let request = UUID()
        seekGeneration = request
        let time = max(0, min(time, max(0, (sessionDurationMs ?? Int.max) - 1)))
        if document?.recording.mediaAvailable == true, !segments.isEmpty {
            guard let target = segments.first(where: { time >= $0.startMs && time < $0.startMs + $0.durationMs }) else {
                generation = UUID()
                controller?.close(); controller = nil
                closeFallback()
                selectedSegmentID = nil
                gapTimeMs = time
                state = .gap
                return
            }
            if selectedSegmentID != target.id || (controller == nil && fallbackPlayer == nil) {
                await openSegment(target.id)
            }
            guard seekGeneration == request, !Task.isCancelled, selectedSegmentID == target.id else { return }
        }
        if fallbackPlayer != nil { seekFallback(toSessionMs: time); return }
        guard let controller, let frame = frame(atSessionMs: time) else { return }
        controller.pause()
        await controller.seek(toFrame: frame)
    }

    func pause() {
        controller?.pause()
        fallbackPlayer?.pause()
    }

    func close() {
        generation = UUID()
        seekGeneration = UUID()
        controller?.close()
        controller = nil
        closeFallback()
        state = .loading
        selectedSegmentID = nil
        hasCaptionTrack = false
        sessionOffsetMs = 0
        document = nil
    }

    private func closeFallback() {
        if let fallbackObserver { fallbackPlayer?.removeTimeObserver(fallbackObserver) }
        fallbackObserver = nil
        fallbackPlayer?.pause()
        fallbackPlayer = nil
        fallbackTimeMs = 0
    }

    // MARK: Sample media

    private func sampleURL(for document: SessionDocument) -> (url: URL, offsetMs: Int)? {
        guard document.sample != nil, let sampleMedia,
              let video = sampleMedia.manifest.media.first(where: { $0.sessionId == document.id && $0.role == .sessionVideo }),
              case .available(let url) = sampleMedia.availability(mediaID: video.mediaId) else { return nil }
        return (url, video.coversSessionMs.fromMs)
    }

    /// The sample media the app bundles (T11): `SampleMedia/` with its manifest beside the files.
    nonisolated static func bundledSampleMedia(in bundle: Bundle = .main) -> SampleMediaCatalog? {
        guard let manifestURL = bundle.url(forResource: "media-manifest", withExtension: "json", subdirectory: "SampleMedia"),
              let data = try? Data(contentsOf: manifestURL),
              let manifest = try? ContractCodec.decode(SampleMediaManifest.self, from: data) else { return nil }
        return SampleMediaCatalog(manifest: manifest, directory: manifestURL.deletingLastPathComponent())
    }
}

/// Caption-track detection (user story 165).
enum ReplayCaptions {
    static func hasCaptionTrack(_ url: URL) async -> Bool {
        let asset = AVURLAsset(url: url)
        let legible = (try? await asset.loadTracks(withMediaCharacteristic: .legible)) ?? []
        return !legible.isEmpty
    }

    /// Turns the media's own captions on or off (the "•••" › Captions toggle).
    @MainActor
    static func show(_ isOn: Bool, on player: AVPlayer) async {
        guard let item = player.currentItem,
              let group = try? await item.asset.loadMediaSelectionGroup(for: .legible) else { return }
        item.select(isOn ? group.options.first : nil, in: group)
    }
}
