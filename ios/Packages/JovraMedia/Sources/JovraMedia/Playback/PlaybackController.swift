@preconcurrency import AVFoundation
import Foundation
import JovraCore
import Observation

/// The one player behind every video screen (screens 10, 12, 13, 14). It wraps `AVPlayer` over a
/// constant-rate original and keeps the playhead as a whole frame index on the clip's rational clock:
///
/// - chase-time seeking with one seek in flight: coarse while dragging, exact on release;
/// - `step(byCount:)` exact frame steps, clamped to the clip;
/// - rates 0.25×–2×, a 10 s skip, and an A–B loop enforced by the item's forward end time;
/// - a short-GOP proxy, built when backward steps are slow and used for every backward step it covers:
///   the proxy's exact frame is shown at once (`still`) while the original chases to the same frame. A proxy
///   holds only a window around the playhead, is named by the original's identity so a later open reuses it,
///   and the proxy folder is kept within a byte budget when a proxy is published and when the controller closes.
///
/// - a program (`setProgram`): a cut of the original, such as rally-only playback's `RallyComposition`, played in
///   its place while the playhead stays on the original's frames.
///
/// Video stays playable when exact stepping is unavailable; that is the caller's fallback (`open` throws
/// `.variableFrameRate`, and a plain `AVPlayer` can still play the file).
@MainActor
@Observable
public final class PlaybackController {
    public let url: URL
    private let savedRotation: SessionSegmentRotationDegrees?
    public let frameRate: FrameRate
    public let frameCount: Int
    /// Exposed for video rendering. Direct mutations bypass the controller's lifecycle.
    @ObservationIgnored public private(set) var player: AVPlayer
    /// The original picture opened after the audio output could not start.
    public private(set) var isPlayingWithoutSound = false

    /// The frame the playhead is on (while dragging: the frame under the finger).
    public private(set) var currentFrame = 0
    /// The player's intent: true from `play()` until `pause()` or the natural end.
    public private(set) var isPlaying = false
    public private(set) var rate: PlaybackRate = .normal
    public private(set) var loop: FrameLoop?
    /// Every repeat of the current loop, for the readout's honesty and for tests.
    public private(set) var loopWraps: [LoopWrap] = []
    /// The proxy's exact frame, shown over the video until the original lands on the same frame.
    public private(set) var still: PlaybackFrame?
    public private(set) var proxyState: ProxyState = .none
    /// False when the item cannot play slower than 1× (the slow rates are then disabled, never faked).
    public private(set) var canPlaySlowForward = true
    /// A cut played in place of the original (`setProgram`); nil plays all of the original.
    public private(set) var program: PlaybackProgram?
    /// True while the picture comes from the program rather than the original.
    public private(set) var isShowingProgram = false
    /// How many times the program has played to its end.
    public private(set) var programEnds = 0

    public var readout: PlaybackReadout { PlaybackReadout(frame: currentFrame, frameRate: frameRate, rate: rate) }
    public var seeksIssued: Int { seeker.issuedCount }
    public var duration: CMTime { CMTime(frame: frameCount, at: frameRate) }

    /// A backward step slower than this (without the proxy) starts building the proxy.
    @ObservationIgnored public let slowBackwardStep: Duration
    @ObservationIgnored private let proxyDirectory: URL?
    /// The original's identity; nil without a proxy folder or when the file cannot be identified (no reuse then).
    @ObservationIgnored private let proxyKey: ProxyKey?
    /// The frames each new proxy holds around the playhead.
    @ObservationIgnored var proxyWindow: ProxyWindowPolicy = .replay
    /// The proxy folder's byte budget, enforced on publication and on close. The proxy in use is never evicted.
    @ObservationIgnored var proxyByteBudget: Int64 = ProxyCache.defaultByteBudget
    /// Windows published for this original in the proxy folder; nil until listed (or after an eviction).
    @ObservationIgnored private var knownProxyWindows: [ClosedRange<Int>]?
    @ObservationIgnored private var evictionTask: Task<Void, Never>?
    @ObservationIgnored private let videoStart: CMTime
    @ObservationIgnored private var stepper: ProxyBackwardStepper?
    @ObservationIgnored private var proxyTask: Task<Void, Never>?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var stillRequest = 0
    @ObservationIgnored private var pendingLoopResume: Int?
    @ObservationIgnored private var loopPositioningTask: Task<Void, Never>?
    @ObservationIgnored private var isClosed = false
    @ObservationIgnored private var programItem: AVPlayerItem?
    @ObservationIgnored private var originalItem: AVPlayerItem?
    @ObservationIgnored private var programEndObserver: (any NSObjectProtocol)?
    /// The program item has landed on the playhead; until then its time means nothing.
    @ObservationIgnored private var programIsPositioned = false
    @ObservationIgnored var seekPlayer: @MainActor (AVPlayer, CMTime, CMTime) async -> Bool = { player, time, tolerance in
        await player.seek(to: time, toleranceBefore: tolerance, toleranceAfter: tolerance)
    }
    @ObservationIgnored var decodeProxyFrame: @MainActor (ProxyBackwardStepper, Int) async throws -> PlaybackFrame = {
        try await $0.frame(at: $1)
    }
    @ObservationIgnored var beforeProxyHandoff: (@MainActor (Data, URL) async -> Void)?
    @ObservationIgnored var beforeProxyVerification: (@Sendable () -> Void)?
    @ObservationIgnored private lazy var seeker = ChaseSeeker { [weak self] time, precision in
        await self?.performSeek(to: time, precision: precision) ?? false
    }

    /// Tolerance either side of a dragging seek.
    public static let coarseTolerance = CMTime(value: 1, timescale: 4)
    public static let defaultSlowBackwardStep: Duration = .milliseconds(100)

    // MARK: Opening

    /// Opens a local original. Missing files, files without video and variable-rate files are typed errors.
    public static func open(url: URL, proxyDirectory: URL? = nil, savedRotation: SessionSegmentRotationDegrees? = nil,
                            slowBackwardStep: Duration = defaultSlowBackwardStep) async throws -> PlaybackController {
        try await open(url: url, proxyDirectory: proxyDirectory, savedRotation: savedRotation, slowBackwardStep: slowBackwardStep) {
            try await $0.waitUntilReady()
        }
    }

    static func open(url: URL, proxyDirectory: URL? = nil, savedRotation: SessionSegmentRotationDegrees? = nil,
                     slowBackwardStep: Duration = defaultSlowBackwardStep,
                     awaitReadiness: @MainActor (PlaybackController) async throws -> Void) async throws -> PlaybackController {
        guard url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { throw PlaybackOpenError.missingFile }
        let info: MediaInfo
        do { info = try await MediaProbe.probe(url) } catch { throw PlaybackOpenError.unreadable }
        guard let video = info.video else { throw PlaybackOpenError.noVideo }
        guard video.isDecodable else { throw PlaybackOpenError.unreadable }
        guard !video.isVariableFrameRate, let rate = video.frameRate else { throw PlaybackOpenError.variableFrameRate }
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let range = try? await track.load(.timeRange) else { throw PlaybackOpenError.noVideo }
        // A leading empty edit belongs to the item timeline, not the clip's video-frame clock.
        let edits = try? await track.load(.segments)
        let firstVideoTime = edits?.first(where: { !$0.isEmpty })?.timeMapping.target.start ?? range.start
        let frames = Self.frameCount(of: CMTimeSubtract(range.end, firstVideoTime), at: rate)
        guard frames > 0 else { throw PlaybackOpenError.noVideo }
        let playable = try await ImportRotation.presentationAsset(asset, saved: savedRotation)
        let key = proxyDirectory == nil ? nil : try? ProxyKey(original: url, frameRate: rate, savedRotation: savedRotation)
        let controller = PlaybackController(url: url, asset: playable, savedRotation: savedRotation,
                                            frameRate: rate, frameCount: frames, videoStart: firstVideoTime,
                                            proxyDirectory: proxyDirectory, proxyKey: key, slowBackwardStep: slowBackwardStep)
        return try await withTaskCancellationHandler {
            do {
                try Task.checkCancellation()
                do {
                    try await awaitReadiness(controller)
                } catch PlaybackOpenError.unreadable where info.audio != nil {
                    try Task.checkCancellation()
                    let silentMovie = try await ImportRotation.presentationAsset(asset, saved: savedRotation, removingAudio: true)
                    try Task.checkCancellation()
                    controller.player.pause()
                    controller.player.replaceCurrentItem(with: nil)
                    controller.player = Self.makePlayer(asset: silentMovie)
                    controller.player.isMuted = true
                    try await awaitReadiness(controller)
                    controller.isPlayingWithoutSound = true
                }
                try Task.checkCancellation()
                if firstVideoTime > .zero, !(await controller.landOriginal(at: 0, precision: .exact)) {
                    try Task.checkCancellation()
                    throw PlaybackOpenError.unreadable
                }
                try Task.checkCancellation()
                controller.observePlayback()
                return controller
            } catch {
                controller.close()
                throw error
            }
        } onCancel: {
            Task { @MainActor in controller.close() }
        }
    }

    /// Whole frames in a constant-rate track's duration (rounded: containers round durations to their timescale).
    static func frameCount(of duration: CMTime, at rate: FrameRate) -> Int {
        guard duration.isNumeric, duration.value > 0 else { return 0 }
        return Int((duration.seconds * rate.framesPerSecond).rounded())
    }

    private init(url: URL, asset: AVAsset, savedRotation: SessionSegmentRotationDegrees?,
                 frameRate: FrameRate, frameCount: Int, videoStart: CMTime,
                 proxyDirectory: URL?, proxyKey: ProxyKey?, slowBackwardStep: Duration) {
        self.url = url
        self.savedRotation = savedRotation
        self.frameRate = frameRate
        self.frameCount = frameCount
        self.videoStart = videoStart.isNumeric ? videoStart : .zero
        self.proxyDirectory = proxyDirectory
        self.proxyKey = proxyKey
        self.slowBackwardStep = slowBackwardStep
        self.player = Self.makePlayer(asset: asset)
    }

    private static func makePlayer(asset: AVAsset) -> AVPlayer {
        let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        player.actionAtItemEnd = .pause
        player.automaticallyWaitsToMinimizeStalling = false
        return player
    }

    private func observePlayback() {
        guard let item = player.currentItem else { return }
        let interval = CMTime(frame: 1, at: frameRate)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.playerTimeChanged(time) }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                                             object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reachedEnd() }
        }
    }

    private func waitUntilReady() async throws {
        guard let item = player.currentItem else { throw PlaybackOpenError.unreadable }
        let deadline = ContinuousClock.now + .seconds(10)
        while item.status == .unknown, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        guard item.status == .readyToPlay else { throw PlaybackOpenError.unreadable }
        canPlaySlowForward = item.canPlaySlowForward
    }

    /// Permanently closes this controller. An already published proxy stays for next time, within the folder's budget.
    public func close() {
        guard !isClosed else { return }
        isClosed = true
        seeker.close()
        player.currentItem?.cancelPendingSeeks()
        player.pause()
        isPlaying = false
        invalidateStill()
        proxyTask?.cancel()
        if proxyState == .building { proxyState = .none }
        evictProxies(keeping: [])
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let programEndObserver { NotificationCenter.default.removeObserver(programEndObserver) }
        timeObserver = nil
        endObserver = nil
        programEndObserver = nil
    }

    // MARK: Transport

    public func play() {
        guard !isClosed else { return }
        if program != nil, loop == nil {
            playProgram()
            return
        }
        invalidateStill()
        let restartFrame: Int?
        if let loop, !loop.contains(currentFrame)
            || (seeker.isIdle && !loop.contains(frame(at: player.currentTime()))) {
            restartFrame = loop.start
        } else if loop == nil, currentFrame >= frameCount - 1 {
            restartFrame = 0
        } else {
            restartFrame = nil
        }
        if let restartFrame {
            currentFrame = restartFrame
            seeker.submit(time(of: restartFrame), precision: .exact)
        }
        isPlaying = true
        player.defaultRate = rate.value
        Task { @MainActor in
            await seeker.settled()
            guard !isClosed, isPlaying else { return }
            if let loop {
                guard loop.contains(frame(at: player.currentTime())) else { pause(); return }
            } else if restartFrame != nil, seeker.lastCompleted == nil {
                pause()
                return
            }
            seeker.playheadMoved()
            player.rate = rate.value
        }
    }

    public func pause() {
        guard !isClosed else { return }
        pendingLoopResume = nil
        isPlaying = false
        player.pause()
        if isShowingProgram {
            if !programIsPositioned {
                restoreOriginal()
            } else if let frame = programFrame(at: player.currentTime()) {
                currentFrame = frame
            }
            return
        }
        if seeker.isIdle { currentFrame = clamp(frame(at: player.currentTime())) }
    }

    public func togglePlayPause() { isPlaying ? pause() : play() }

    /// Changes the rate; a slow rate on an item that cannot play slow forward is refused.
    @discardableResult
    public func setRate(_ newRate: PlaybackRate) -> Bool {
        guard !isClosed, !newRate.isSlow || canPlaySlowForward else { return false }
        rate = newRate
        player.defaultRate = newRate.value
        if player.rate != 0 { player.rate = newRate.value }
        return true
    }

    // MARK: Seeking

    /// Requests `frame` and waits for the seek queue to drain. A failed latest seek restores the playhead readout.
    public func seek(toFrame frame: Int, precision: SeekPrecision = .exact) async {
        guard !isClosed else { return }
        leaveProgram()
        invalidateStill()
        let target = clamp(frame)
        currentFrame = target
        await landOriginal(at: target, precision: precision)
    }

    /// A drag position: the readout follows at once, the player chases with a coarse seek.
    public func scrub(toFrame frame: Int) {
        guard !isClosed else { return }
        if isPlaying { pause() }
        leaveProgram()
        invalidateStill()
        currentFrame = clamp(frame)
        seeker.submit(time(of: currentFrame), precision: .coarse)
    }

    /// Submit an exact, paused target in gesture order without waiting for the decoder.
    public func finishScrub(atFrame frame: Int) {
        guard let request = submitFinalScrub(atFrame: frame) else { return }
        let generation = stillRequest
        Task { @MainActor [weak self] in
            await self?.waitForOriginalLanding(request, generation: generation)
        }
    }

    /// Submit an exact, paused target and wait for the seek queue to drain.
    public func endScrub(atFrame frame: Int) async {
        guard let request = submitFinalScrub(atFrame: frame) else { return }
        await waitForOriginalLanding(request, generation: stillRequest)
    }

    private func submitFinalScrub(atFrame frame: Int) -> ChaseSeeker.Request? {
        guard !isClosed else { return nil }
        if isPlaying { pause() }
        leaveProgram()
        invalidateStill()
        currentFrame = clamp(frame)
        let request = ChaseSeeker.Request(time: time(of: currentFrame), precision: .exact)
        seeker.submit(request.time, precision: request.precision)
        return request
    }

    /// Steps whole frames (negative is backward), pausing playback first. Clamped to the clip.
    public func step(byCount count: Int) async {
        guard !isClosed else { return }
        if isPlaying { pause() }
        leaveProgram()
        let target = clamp(currentFrame + count)
        guard count != 0, target != currentFrame else { return }
        invalidateStill()
        currentFrame = target
        if count < 0 {
            let request = stillRequest
            let covering = await proxyStepper(covering: target)
            guard !isClosed, request == stillRequest else { return }
            if let stepper = covering {
                await step(backTo: target, with: stepper, request: request)
                return
            }
        }
        let started = ContinuousClock.now
        let landed = await landOriginal(at: target, precision: .exact)
        if landed, count < 0, ContinuousClock.now - started > slowBackwardStep { startProxyIfNeeded(around: target) }
    }

    /// The proxy's exact frame is shown at once while the original chases to the same frame.
    private func step(backTo target: Int, with stepper: ProxyBackwardStepper, request: Int) async {
        seeker.submit(time(of: target), precision: .exact)
        do {
            let frame = try await decodeProxyFrame(stepper, target)
            if request == stillRequest, currentFrame == target {
                still = frame
                clearStillWhenLanded(request: request, target: target)
            }
        } catch {
            guard request == stillRequest else { return }
            if !(error is CancellationError) {
                // A proxy that cannot decode the frame is never used again, here or by a later open.
                proxyState = .failed
                if self.stepper === stepper { self.stepper = nil }
                discardProxy(stepper.proxy)
            }
            await seeker.settled()
            guard request == stillRequest else { return }
            if seeker.lastCompleted != .init(time: time(of: target), precision: .exact) {
                currentFrame = clamp(frame(at: player.currentTime()))
            }
        }
    }

    /// Skips by whole seconds (negative is back), clamped to the clip.
    public func skip(seconds: Int) async {
        guard !isClosed else { return }
        if isPlaying { pause() }
        let frames = seconds * frameRate.frames / frameRate.perSeconds
        await seek(toFrame: currentFrame + frames, precision: .exact)
    }

    /// Waits for the seek queue and the latest loop-position readout update, or close.
    public func settle() async {
        while !isClosed {
            let generation = stillRequest
            await seeker.settled()
            guard !isClosed else { return }
            await loopPositioningTask?.value
            if stillRequest == generation, seeker.isIdle { return }
        }
    }

    // MARK: Loop

    /// Sets or clears the A–B loop. A playhead outside the new loop moves to A.
    public func setLoop(_ newLoop: FrameLoop?) {
        guard !isClosed else { return }
        leaveProgram()
        if pendingLoopResume != nil { currentFrame = clamp(frame(at: player.currentTime())) }
        pendingLoopResume = nil
        loop = newLoop
        loopWraps = []
        player.currentItem?.forwardPlaybackEndTime = newLoop.map { itemTime(time(of: $0.end + 1)) } ?? .invalid
        if let newLoop, !newLoop.contains(currentFrame) || !newLoop.contains(frame(at: player.currentTime())) {
            let resume = isPlaying
            if resume { pause() }
            invalidateStill()
            currentFrame = newLoop.start
            let generation = stillRequest
            if resume { pendingLoopResume = generation }
            seeker.submit(time(of: newLoop.start), precision: .exact)
            loopPositioningTask = Task { @MainActor in
                await seeker.settled()
                guard !isClosed else { return }
                let shouldResume = pendingLoopResume == generation
                if shouldResume { pendingLoopResume = nil }
                guard stillRequest == generation else { return }
                let actual = clamp(frame(at: player.currentTime()))
                currentFrame = actual
                if shouldResume, self.loop == newLoop, newLoop.contains(actual) { play() }
            }
        }
    }

    // MARK: Program

    /// Plays `newProgram` in place of the original, at once if the video is playing and otherwise from the next
    /// `play()`; nil returns to all of the original at the same frame. While the program plays, the playhead follows
    /// it on the original's frames, and time between its pieces never plays. The frame tools work on the original:
    /// a seek, scrub, step or loop goes back to it at the same frame first, and an A–B loop always plays the original.
    public func setProgram(_ newProgram: PlaybackProgram?) {
        guard !isClosed else { return }
        let resume = isPlaying
        if isShowingProgram { leaveProgram() } else if resume { pause() }
        if let programEndObserver { NotificationCenter.default.removeObserver(programEndObserver) }
        programEndObserver = nil
        program = newProgram
        programItem = newProgram.map { AVPlayerItem(asset: $0.asset) }
        if let programItem {
            programEndObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                                                        object: programItem, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.programReachedEnd() }
            }
        }
        if resume { play() }
    }

    /// A rally-only program cut from this original, which starts at `sessionOffsetMs` on the session clock. It is
    /// shown the same way up as the original, and stays silent when the original plays without sound.
    public func program(from rally: RallyComposition, sessionOffsetMs: Int) async -> PlaybackProgram? {
        let composition = rally.composition
        if let savedRotation, let track = composition.tracks.first(where: { $0.mediaType == .video }),
           let size = try? await track.load(.naturalSize) {
            track.preferredTransform = ImportRotation.displayTransform(track.preferredTransform, size: size, saved: savedRotation)
        }
        if isPlayingWithoutSound {
            for track in composition.tracks where track.mediaType == .audio { composition.removeTrack(track) }
        }
        return PlaybackProgram(rally: rally, sessionOffsetMs: sessionOffsetMs)
    }

    /// Starts the program from the playhead: time between pieces, or after the last, plays on from the next piece
    /// (or the first).
    private func playProgram() {
        guard let program, let item = programItem else { return }
        invalidateStill()
        isPlaying = true
        player.defaultRate = rate.value
        let generation = stillRequest
        Task { @MainActor in
            await seeker.settled()
            guard !isClosed, isPlaying, stillRequest == generation, programItem === item else { return }
            var start = program.programTime(atClipTime: time(of: currentFrame)) ?? .zero
            // At the program's last frame, play starts it again, as the original does at its end.
            if CMTimeCompare(CMTimeAdd(start, CMTime(frame: 1, at: frameRate)), program.duration) >= 0 { start = .zero }
            if !isShowingProgram {
                originalItem = player.currentItem
                player.replaceCurrentItem(with: item)
                isShowingProgram = true
            }
            let ready = await programReady(item)
            guard !isClosed, isPlaying, stillRequest == generation, player.currentItem === item else { return }
            guard ready, await seekPlayer(player, start, .zero) else {
                // A program that cannot play leaves the original on screen, paused at the same frame.
                if !isClosed, player.currentItem === item {
                    isPlaying = false
                    restoreOriginal()
                }
                return
            }
            guard !isClosed, isPlaying, stillRequest == generation, player.currentItem === item else { return }
            programIsPositioned = true
            if let frame = programFrame(at: start) { currentFrame = frame }
            player.rate = rate.value
        }
    }

    /// Puts the original back under the playhead, paused at the frame the program showed.
    private func leaveProgram() {
        guard isShowingProgram else { return }
        if isPlaying { pause() }
        guard isShowingProgram else { return }
        restoreOriginal()
    }

    private func restoreOriginal() {
        player.replaceCurrentItem(with: originalItem)
        originalItem = nil
        isShowingProgram = false
        programIsPositioned = false
        seeker.submit(time(of: currentFrame), precision: .exact)
    }

    private func programReady(_ item: AVPlayerItem) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(10)
        while item.status == .unknown, ContinuousClock.now < deadline, !isClosed {
            try? await Task.sleep(for: .milliseconds(5))
        }
        return item.status == .readyToPlay
    }

    private func programReachedEnd() {
        guard !isClosed, isShowingProgram else { return }
        isPlaying = false
        if let end = program?.pieces.last?.clipEnd { currentFrame = clamp(end.frameIndex(at: frameRate) - 1) }
        programEnds += 1
    }

    /// The original's frame on screen at a program time.
    private func programFrame(at programTime: CMTime) -> Int? {
        program?.clipTime(atProgramTime: programTime).map { clamp($0.frameIndex(at: frameRate)) }
    }

    // MARK: Proxy

    /// Makes a proxy covering the playhead ready now: reuses one an earlier open published, or builds its window
    /// (no-op without a proxy folder, or when one covers the playhead or is building).
    public func buildProxy() async {
        let frame = currentFrame
        if await proxyStepper(covering: frame) != nil { return }
        startProxyIfNeeded(around: frame)
        await proxyTask?.value
    }

    /// Returns when proxy work that has started (a build, then any eviction) has finished.
    public func waitForProxy() async {
        await proxyTask?.value
        await evictionTask?.value
    }

    /// The stepper whose window holds `frame`: the one in use, or one reused from the proxy folder.
    private func proxyStepper(covering frame: Int) async -> ProxyBackwardStepper? {
        if let stepper, stepper.proxy.covers(frame) { return stepper }
        return await reuseProxy(covering: frame)
    }

    /// Reopens a proxy published for this original (by this or an earlier open) whose window holds `frame`.
    /// A file that is not exactly the movie its name promises is deleted, so a new build can take its place.
    private func reuseProxy(covering frame: Int) async -> ProxyBackwardStepper? {
        guard !isClosed, proxyState != .failed, proxyTask == nil, let proxyDirectory, let proxyKey else { return nil }
        let cache = ProxyCache(directory: proxyDirectory), rate = frameRate
        if knownProxyWindows == nil {
            let listed = await Task.detached(priority: .userInitiated) { try? cache.windows(for: proxyKey) }.value
            guard !isClosed else { return nil }
            if knownProxyWindows == nil { knownProxyWindows = listed ?? [] }
        }
        guard knownProxyWindows?.contains(where: { $0.contains(frame) }) == true else { return nil }
        let reused = await Task.detached(priority: .userInitiated) { () -> ProxyBackwardStepper? in
            guard let proxy = try? cache.reuse(proxyKey, covering: frame) else { return nil }
            do {
                return try await ProxyBackwardStepper.adopt(proxy, frameRate: rate)
            } catch {
                cache.remove(proxy.url.lastPathComponent)
                return nil
            }
        }.value
        guard !isClosed, proxyState != .failed, proxyTask == nil else { return nil }
        if let stepper, stepper.proxy.covers(frame) { return stepper }
        guard let reused else {
            knownProxyWindows?.removeAll { $0.contains(frame) }
            return nil
        }
        stepper = reused
        proxyState = .ready
        return reused
    }

    private func startProxyIfNeeded(around frame: Int) {
        guard !isClosed, let proxyDirectory, proxyTask == nil, proxyState != .failed else { return }
        if let stepper, stepper.proxy.covers(frame) { return }
        let window = proxyWindow.frames(around: frame, frameCount: frameCount, frameRate: frameRate)
        let name = proxyKey.map { ProxyCache.name(for: $0, frames: window) }
        proxyState = .building
        let url = url, rate = frameRate, rotation = savedRotation
        proxyTask = Task { @MainActor [weak self] in
            let encoder = Task.detached(priority: .utility) {
                try await ShortGOPProxy.encode(from: url, into: proxyDirectory, frameRate: rate, savedRotation: rotation,
                                               frames: window, name: name)
            }
            let result = await withTaskCancellationHandler {
                await encoder.result
            } onCancel: {
                encoder.cancel()
            }
            let staged = try? result.get()
            guard let self else { return }
            defer { self.proxyTask = nil }
            guard !self.isClosed else { return }
            guard let staged else {
                self.proxyState = .failed
                return
            }
            do {
                if let beforeProxyHandoff = self.beforeProxyHandoff {
                    await beforeProxyHandoff(try staged.movie.evidenceBytes(), staged.retiredWriter)
                }
                // Order the filesystem commit with close. Verify the committed clone off the main actor.
                guard !self.isClosed else { return }
                let publication = try staged.commit(expectedFrameCount: window.count)
                let verified = try await publication.verified(beforeVerification: self.beforeProxyVerification)
                guard !self.isClosed else { return }
                try withExtendedLifetime(verified) {
                    let proxy = ShortGOPProxy(url: try verified.acknowledge(), frameCount: staged.frameCount,
                                              firstFrame: staged.firstFrame)
                    self.stepper = try ProxyBackwardStepper(proxy: proxy, frameRate: rate)
                    self.proxyState = .ready
                    self.knownProxyWindows?.append(window)
                    self.evictProxies(keeping: [proxy.url.lastPathComponent])
                }
            } catch {
                if !self.isClosed { self.proxyState = .failed }
            }
        }
    }

    /// Keeps the proxy folder within its budget, least recently used first, never touching `keeping`.
    private func evictProxies(keeping: Set<String>) {
        guard let proxyDirectory else { return }
        knownProxyWindows = nil
        let budget = proxyByteBudget, previous = evictionTask
        evictionTask = Task.detached(priority: .utility) {
            await previous?.value
            _ = try? ProxyCache(directory: proxyDirectory).evict(budget: budget, keeping: keeping)
        }
    }

    /// Deletes a proxy that failed to decode so no later open reuses it.
    private func discardProxy(_ proxy: ShortGOPProxy) {
        guard let proxyDirectory else { return }
        knownProxyWindows = nil
        let name = proxy.url.lastPathComponent, previous = evictionTask
        evictionTask = Task.detached(priority: .utility) {
            await previous?.value
            ProxyCache(directory: proxyDirectory).remove(name)
        }
    }

    // MARK: Player callbacks

    private func performSeek(to time: CMTime, precision: SeekPrecision) async -> Bool {
        guard !isClosed else { return false }
        let tolerance = precision == .exact ? CMTime.zero : Self.coarseTolerance
        return await seekPlayer(player, itemTime(time), tolerance)
    }

    @discardableResult
    private func landOriginal(at target: Int, precision: SeekPrecision) async -> Bool {
        let request = ChaseSeeker.Request(time: time(of: target), precision: precision)
        seeker.submit(request.time, precision: request.precision)
        return await waitForOriginalLanding(request, generation: stillRequest)
    }

    @discardableResult
    private func waitForOriginalLanding(_ request: ChaseSeeker.Request, generation: Int) async -> Bool {
        await seeker.settled()
        guard !isClosed, stillRequest == generation else { return false }
        let landed = seeker.lastCompleted == request
        if !landed { currentFrame = clamp(frame(at: player.currentTime())) }
        return landed
    }

    private func invalidateStill() {
        pendingLoopResume = nil
        stillRequest &+= 1
        still = nil
    }

    private func clearStillWhenLanded(request: Int, target: Int) {
        // Completion is recorded by the seeker after the player callback returns.
        Task { @MainActor [weak self] in
            guard let self else { return }
            await seeker.settled()
            if stillRequest == request, still?.index == target,
               seeker.lastCompleted == .init(time: time(of: target), precision: .exact) { still = nil }
        }
    }

    private func playerTimeChanged(_ time: CMTime) {
        guard !isClosed, isPlaying, player.rate != 0 else { return }
        if isShowingProgram {
            if programIsPositioned, let frame = programFrame(at: time) { currentFrame = frame }
            return
        }
        guard seeker.isIdle else { return }
        currentFrame = clamp(frame(at: time))
    }

    private func reachedEnd() {
        guard !isClosed else { return }
        let ended = clamp(frame(at: player.currentTime()))
        guard let loop, isPlaying else {
            isPlaying = false
            currentFrame = ended
            return
        }
        currentFrame = loop.start
        let generation = stillRequest
        Task { @MainActor in
            guard !isClosed, isPlaying, self.loop == loop, stillRequest == generation else { return }
            let landed = await landOriginal(at: loop.start, precision: .exact)
            guard !isClosed, isPlaying, self.loop == loop, stillRequest == generation else { return }
            guard landed else { pause(); return }
            loopWraps.append(LoopWrap(endedAt: ended, restartedAt: frame(at: player.currentTime())))
            seeker.playheadMoved()
            player.rate = rate.value
        }
    }

    // MARK: Clock

    private func time(of frame: Int) -> CMTime { CMTime(frame: frame, at: frameRate) }
    private func itemTime(_ clipTime: CMTime) -> CMTime { CMTimeAdd(videoStart, clipTime) }

    private func frame(at playerTime: CMTime) -> Int {
        CMTimeSubtract(playerTime, videoStart).frameIndex(at: frameRate)
    }

    private func clamp(_ frame: Int) -> Int { min(max(frame, 0), frameCount - 1) }
}
