import JovraCore
import JovraMedia
import Observation

/// The original Replay has open on its frame-accurate player, and the session time it covers.
struct RallyOnlyOriginal: Equatable {
    var id: ObjectIdentifier
    var sessionStartMs: Int
    var sessionEndMs: Int
}

/// The player rally-only playback drives: Replay's own playback model, in session milliseconds.
@MainActor
protocol RallyOnlyPlayer: AnyObject {
    var currentSessionMs: Int { get }
    var isPlayingVideo: Bool { get }
    /// False on the plain player Replay falls back to for a video whose frame rate changes as it plays: that player
    /// cannot play a cut.
    var playsCuts: Bool { get }
    /// The original open on the frame-accurate player; nil while loading, in a recording gap or on the plain player.
    var openedOriginal: RallyOnlyOriginal? { get }
    /// How many times a cut has played to its end on the opened original.
    var cutEnds: Int { get }
    /// Moves to a session time and leaves the video paused there.
    func seek(toSessionMs time: Int) async
    func playVideo()
    func pause()
    /// Cuts the plan's ranges from the opened original into a `RallyComposition`; nil when none of them is in it.
    func makeCut(_ plan: RallyOnlyPlan) async -> PlaybackProgram?
    /// Plays `cut` in place of the full video (nil: the full video), carrying on playing if the video was playing.
    func useCut(_ cut: PlaybackProgram?)
}

extension ReplayPlaybackModel: RallyOnlyPlayer {
    var isPlayingVideo: Bool {
        if let controller { return controller.isPlaying }
        return (fallbackPlayer?.rate ?? 0) != 0
    }

    var playsCuts: Bool { fallbackPlayer == nil }

    var openedOriginal: RallyOnlyOriginal? {
        guard state == .ready, let controller else { return nil }
        let length = Int((controller.duration.seconds * 1_000).rounded(.down))
        return RallyOnlyOriginal(id: ObjectIdentifier(controller), sessionStartMs: sessionOffsetMs,
                                 sessionEndMs: sessionOffsetMs + length)
    }

    var cutEnds: Int { controller?.programEnds ?? 0 }

    func playVideo() {
        if let controller { controller.play() } else { fallbackPlayer?.play() }
    }

    func makeCut(_ plan: RallyOnlyPlan) async -> PlaybackProgram? {
        guard let controller else { return nil }
        let offset = sessionOffsetMs
        let source = RallySource(url: controller.url, sessionStartMs: offset)
        guard let rally = try? await RallyComposition.build(plan: plan, sources: [source]),
              self.controller === controller else { return nil }
        return await controller.program(from: rally, sessionOffsetMs: offset)
    }

    func useCut(_ cut: PlaybackProgram?) { controller?.setProgram(cut) }
}

/// Where rally-only settings are read and saved: the local library, or a fake in tests.
protocol RallyOnlyDocuments: Sendable {
    func load(_ id: SessionID) async throws -> SessionDocument
    func setRallyRolls(preRollMs: Int, postRollMs: Int, for id: SessionID) async throws -> SessionDocument
    func setRallyClipRolls(targetId: String, preRollMs: Int?, postRollMs: Int?, for id: SessionID) async throws -> SessionDocument
    func setRallyClipsExcluded(_ targetIds: [String], excluded: Bool, for id: SessionID) async throws -> SessionDocument
}

extension LocalCaptureLibrary: RallyOnlyDocuments {}

/// Where rally-only playback goes next (N7). Pure, so it is tested without a player.
enum RallyOnlyPlayhead {
    /// A seek can land a frame short of where it was asked to go; closer than this to a time counts as on it.
    static let toleranceMs = 50

    /// Where turning rally-only playback on moves a playhead that sits in skipped time: the next clip, if any.
    static func entry(playheadMs: Int, plan: RallyOnlyPlan) -> Int? {
        guard let gap = plan.gaps.first(where: { playheadMs >= $0.range.fromMs && playheadMs < $0.range.toMs - toleranceMs }),
              gap.range.toMs < plan.durationMs else { return nil }
        return gap.range.toMs
    }

    /// The first clip that starts at or after a session time: where playback carries on after an original whose
    /// cut has ended. Nil after the last clip.
    static func nextClip(from ms: Int, plan: RallyOnlyPlan) -> Int? {
        plan.ranges.first { $0.range.fromMs >= ms - toleranceMs }?.range.fromMs
    }

    /// A skipped stretch shown by its chip has been played (or left): the playhead is past its end or before it.
    static func hasLeft(_ showing: MediaRange, playheadMs: Int) -> Bool {
        playheadMs >= showing.toMs - toleranceMs || playheadMs < showing.fromMs - toleranceMs
    }
}

/// Rally-only playback for one session (N7, user stories 192–195). Turned on, Replay's player plays a
/// `RallyComposition` cut from the session document's points and marks in place of the full video; the playhead
/// stays on the original's frames, so the scoreboard, the timeline and the readout keep the full video's time, and
/// the frame tools step the original. A chip plays its skipped stretch from the full video once, then the cut takes
/// over again. Settings are saved in the session document.
@MainActor
@Observable
final class RallyOnlyModel {
    let session: SessionID
    private(set) var summary: RallyOnlySummary?
    private(set) var hasLoaded = false
    private(set) var isOn = false
    /// The skipped stretch a chip is playing once ("Showing 0:42").
    private(set) var showing: MediaRange?
    private(set) var saveFailed = false
    /// The plan in use; follows `summary` unless a test sets it directly.
    private(set) var plan: RallyOnlyPlan?
    /// The seek a turn-on, a chip or the move to the next original started; tests await it.
    @ObservationIgnored private(set) var lastMove: Task<Void, Never>?
    @ObservationIgnored private weak var player: (any RallyOnlyPlayer)?
    @ObservationIgnored private var documents: (any RallyOnlyDocuments)?
    @ObservationIgnored private var watchTask: Task<Void, Never>?
    @ObservationIgnored private var isMoving = false
    @ObservationIgnored private let watches: Bool
    /// The cut made for the opened original and the plan, and whether the player is playing it.
    @ObservationIgnored private var cut: (original: RallyOnlyOriginal, plan: RallyOnlyPlan, program: PlaybackProgram?)?
    @ObservationIgnored private var isCutInUse = false
    @ObservationIgnored private var seenCutEnds = 0

    /// - Parameter watches: follows the player's changes (another original opened, a cut played to its end, the
    ///   playhead leaving a shown stretch). Tests turn it off and call `reconcile()`.
    init(session: SessionID, watches: Bool = true) {
        self.session = session
        self.watches = watches
    }

    /// Something to play: the session has clips and at least one is ticked.
    var isAvailable: Bool { plan.map { !$0.ranges.isEmpty } ?? false }

    /// The video can play a cut: false on the plain player for a video whose frame rate changes as it plays.
    var playsCuts: Bool { player?.playsCuts ?? true }

    /// Ties the model to the Replay that is open. A new Replay starts on the full video.
    func attach(_ player: any RallyOnlyPlayer) {
        guard self.player !== player else { return }
        stopWatching()
        self.player = player
        isOn = false
        showing = nil
        cut = nil
        isCutInUse = false
    }

    func use(plan: RallyOnlyPlan) { self.plan = plan }

    /// Reads the session document again, so points added or corrected since are cut around.
    func open(documents: any RallyOnlyDocuments) async {
        self.documents = documents
        guard let document = try? await documents.load(session) else { hasLoaded = true; return }
        apply(document)
    }

    func setOn(_ on: Bool) async {
        if on, let documents { await open(documents: documents) }
        guard on, isAvailable, playsCuts, let plan else {
            turnOff()
            return
        }
        isOn = true
        showing = nil
        if let player, let target = RallyOnlyPlayhead.entry(playheadMs: player.currentSessionMs, plan: plan) {
            move(to: target, thenPlay: player.isPlayingVideo)
            await lastMove?.value
        }
        await updateCut()
        startWatching()
    }

    /// Plays a skipped stretch once from the full video; the chip reads "Showing 0:42" until the playhead leaves it.
    func show(_ gap: RallyOnlyPlan.Gap) {
        guard isOn, let player else { return }
        showing = gap.range
        isCutInUse = false
        player.useCut(nil)
        move(to: gap.range.fromMs, thenPlay: true)
    }

    /// Brings rally-only playback in line with the player: a cut for a newly opened original, the next original
    /// after a cut has played to its end, and the cut again once a shown stretch has played.
    func reconcile() async {
        guard isOn, !isMoving, let player, let plan else { return }
        if let showing {
            guard RallyOnlyPlayhead.hasLeft(showing, playheadMs: player.currentSessionMs) else { return }
            self.showing = nil
        }
        guard let cut, cut.original == player.openedOriginal, cut.plan == plan else {
            await updateCut()
            return
        }
        if !isCutInUse {
            isCutInUse = true
            player.useCut(cut.program)
        }
        if player.cutEnds != seenCutEnds {
            seenCutEnds = player.cutEnds
            if let next = RallyOnlyPlayhead.nextClip(from: cut.original.sessionEndMs, plan: plan) {
                move(to: next, thenPlay: true)
            }
        }
    }

    func setRolls(preRollMs: Int, postRollMs: Int) async {
        await save { try await $0.setRallyRolls(preRollMs: preRollMs, postRollMs: postRollMs, for: $1) }
    }

    /// One clip's own pre-roll or post-roll (story 195); nil leaves that side as it is.
    func setClipRolls(_ targetId: String, preRollMs: Int?, postRollMs: Int?) async {
        await save { try await $0.setRallyClipRolls(targetId: targetId, preRollMs: preRollMs, postRollMs: postRollMs, for: $1) }
    }

    func setIncluded(_ targetIds: [String], _ included: Bool) async {
        guard !targetIds.isEmpty else { return }
        await save { try await $0.setRallyClipsExcluded(targetIds, excluded: !included, for: $1) }
    }

    // MARK: Private

    private func save(_ edit: (any RallyOnlyDocuments, SessionID) async throws -> SessionDocument) async {
        guard let documents else { saveFailed = true; return }
        do {
            apply(try await edit(documents, session))
            saveFailed = false
        } catch {
            saveFailed = true
        }
        if isOn, showing == nil { await updateCut() }
    }

    private func apply(_ document: SessionDocument) {
        summary = RallyOnlySummary(document: document)
        plan = summary?.plan
        hasLoaded = true
        if isOn, !isAvailable { turnOff() }
    }

    private func turnOff() {
        isOn = false
        showing = nil
        stopWatching()
        cut = nil
        if isCutInUse { player?.useCut(nil) }
        isCutInUse = false
    }

    /// Cuts the plan from the opened original and plays the cut in place of the full video. An original with no
    /// clip in it is passed over while the video plays.
    private func updateCut() async {
        guard isOn, showing == nil, let player, let plan, let original = player.openedOriginal else { return }
        let program = await player.makeCut(plan)
        guard isOn, showing == nil, self.plan == plan, player.openedOriginal == original else { return }
        cut = (original, plan, program)
        seenCutEnds = player.cutEnds
        isCutInUse = true
        player.useCut(program)
        guard program == nil, player.isPlayingVideo else { return }
        if let next = RallyOnlyPlayhead.nextClip(from: max(original.sessionEndMs, player.currentSessionMs), plan: plan) {
            move(to: next, thenPlay: true)
        } else {
            player.pause()
        }
    }

    private func move(to target: Int, thenPlay: Bool) {
        guard let player else { return }
        isMoving = true
        lastMove = Task { [weak self] in
            await player.seek(toSessionMs: target)
            if thenPlay { player.playVideo() }
            self?.isMoving = false
        }
    }

    private func startWatching() {
        guard watches, watchTask == nil else { return }
        watchTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isOn, let player = self.player else { return }
                await self.reconcile()
                await Self.untilPlayerChanges(player, playhead: self.showing != nil || self.isMoving)
            }
        }
    }

    /// Returns when the opened original, the cut's end count or play and pause change (and, while a stretch is
    /// shown, the playhead), or on cancellation. Nothing is polled.
    private static func untilPlayerChanges(_ player: any RallyOnlyPlayer, playhead: Bool) async {
        let (changes, continuation) = AsyncStream<Void>.makeStream()
        withObservationTracking {
            _ = player.openedOriginal
            _ = player.cutEnds
            _ = player.isPlayingVideo
            if playhead { _ = player.currentSessionMs }
        } onChange: {
            continuation.finish()
        }
        for await _ in changes {}
    }

    private func stopWatching() {
        watchTask?.cancel()
        watchTask = nil
    }
}

/// One rally-only model per session, shared by the transport toggle, the timeline chips and the card.
@MainActor
enum RallyOnlyModels {
    private static var models: [SessionID: RallyOnlyModel] = [:]

    static func model(for session: SessionID) -> RallyOnlyModel {
        if let model = models[session] { return model }
        let model = RallyOnlyModel(session: session)
        models[session] = model
        return model
    }

    /// The model if rally-only playback has been set up for this session in this launch.
    static func existing(for session: SessionID) -> RallyOnlyModel? { models[session] }
}
