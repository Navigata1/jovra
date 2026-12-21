import JovraCore
import Observation

/// The player rally-only playback drives: Replay's own playback model, in session milliseconds.
@MainActor
protocol RallyOnlyPlayer: AnyObject {
    var currentSessionMs: Int { get }
    var isPlayingVideo: Bool { get }
    /// Moves to a session time and leaves the video paused there.
    func seek(toSessionMs time: Int) async
    func playVideo()
    func pause()
}

extension ReplayPlaybackModel: RallyOnlyPlayer {
    var isPlayingVideo: Bool {
        if let controller { return controller.isPlaying }
        return (fallbackPlayer?.rate ?? 0) != 0
    }

    func playVideo() {
        if let controller { controller.play() } else { fallbackPlayer?.play() }
    }
}

/// Where rally-only settings are read and saved: the local library, or a fake in tests.
protocol RallyOnlyDocuments: Sendable {
    func load(_ id: SessionID) async throws -> SessionDocument
    func setRallyRolls(preRollMs: Int, postRollMs: Int, for id: SessionID) async throws -> SessionDocument
    func setRallyClipRolls(targetId: String, preRollMs: Int?, postRollMs: Int?, for id: SessionID) async throws -> SessionDocument
    func setRallyClipsExcluded(_ targetIds: [String], excluded: Bool, for id: SessionID) async throws -> SessionDocument
}

extension LocalCaptureLibrary: RallyOnlyDocuments {}

/// The rule that keeps the playhead out of skipped time (N7). Pure, so it is tested without a player.
enum RallyOnlyPlayhead {
    enum Move: Equatable {
        case stay
        case jump(toMs: Int)
        case pause
    }

    struct Step: Equatable {
        var move: Move
        /// The skipped stretch still being shown, if any.
        var showing: MediaRange?
    }

    /// A seek can land a frame short of where it was asked to go; closer than this to the next clip counts as in it.
    static let toleranceMs = 50

    static func next(playheadMs: Int, isPlaying: Bool, plan: RallyOnlyPlan, showing: MediaRange?) -> Step {
        if let showing {
            if playheadMs >= showing.fromMs - toleranceMs && playheadMs < showing.toMs { return Step(move: .stay, showing: showing) }
        }
        guard isPlaying, let gap = plan.gaps.first(where: { playheadMs >= $0.range.fromMs && playheadMs < $0.range.toMs - toleranceMs })
        else { return Step(move: .stay, showing: nil) }
        // Skipped time after the last clip: rally-only playback has reached its end.
        if gap.range.toMs >= plan.durationMs { return Step(move: .pause, showing: nil) }
        return Step(move: .jump(toMs: gap.range.toMs), showing: nil)
    }

    /// Where turning rally-only playback on moves a playhead that sits in skipped time: the next clip, if any.
    static func entry(playheadMs: Int, plan: RallyOnlyPlan) -> Int? {
        guard let gap = plan.gaps.first(where: { playheadMs >= $0.range.fromMs && playheadMs < $0.range.toMs - toleranceMs }),
              gap.range.toMs < plan.durationMs else { return nil }
        return gap.range.toMs
    }
}

/// Rally-only playback for one session (N7, user stories 192–195). It plays the original video and moves the
/// playhead over the time between clips, so the frame tools, the scoreboard and the timeline keep session time; an
/// export cuts the same plan into a `RallyComposition` (ADR-0033, proposed). Settings are saved in the session
/// document.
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
    /// The seek a turn-on, a jump or a chip started; tests await it.
    @ObservationIgnored private(set) var lastMove: Task<Void, Never>?
    @ObservationIgnored private weak var player: (any RallyOnlyPlayer)?
    @ObservationIgnored private var documents: (any RallyOnlyDocuments)?
    @ObservationIgnored private var followTask: Task<Void, Never>?
    @ObservationIgnored private var isMoving = false
    @ObservationIgnored private let follows: Bool

    /// How often the playhead is checked while the video plays with rally-only playback on: about two frames at
    /// 60 fps. While it is paused the model waits for playback to start instead, so an idle Replay stays idle.
    static let followInterval: Duration = .milliseconds(33)
    /// The longest a paused wait lasts, for a fallback player whose play state cannot be observed.
    static let pausedRecheck: Duration = .seconds(1)

    init(session: SessionID, follows: Bool = true) {
        self.session = session
        self.follows = follows
    }

    /// Something to play: the session has clips and at least one is ticked.
    var isAvailable: Bool { plan.map { !$0.ranges.isEmpty } ?? false }

    /// Ties the model to the Replay that is open. A new Replay starts on the full video.
    func attach(_ player: any RallyOnlyPlayer) {
        guard self.player !== player else { return }
        stopFollowing()
        self.player = player
        isOn = false
        showing = nil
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
        guard on, isAvailable, let plan else {
            isOn = false
            showing = nil
            stopFollowing()
            return
        }
        isOn = true
        showing = nil
        if let player, let target = RallyOnlyPlayhead.entry(playheadMs: player.currentSessionMs, plan: plan) {
            move(to: target, thenPlay: player.isPlayingVideo)
        }
        startFollowing()
    }

    /// Plays a skipped stretch once from its start; the chip reads "Showing 0:42" until the playhead leaves it.
    func show(_ gap: RallyOnlyPlan.Gap) {
        guard isOn else { return }
        showing = gap.range
        move(to: gap.range.fromMs, thenPlay: true)
    }

    /// One check of the playhead against the plan.
    func follow() {
        guard isOn, !isMoving, let player, let plan else { return }
        let step = RallyOnlyPlayhead.next(playheadMs: player.currentSessionMs, isPlaying: player.isPlayingVideo,
                                          plan: plan, showing: showing)
        if showing != step.showing { showing = step.showing }
        switch step.move {
        case .stay: break
        case .pause: player.pause()
        case .jump(let target): move(to: target, thenPlay: true)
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
    }

    private func apply(_ document: SessionDocument) {
        summary = RallyOnlySummary(document: document)
        plan = summary?.plan
        hasLoaded = true
        if isOn, !isAvailable {
            isOn = false
            showing = nil
            stopFollowing()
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

    private func startFollowing() {
        guard follows, followTask == nil else { return }
        followTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let player = self.player else { return }
                self.follow()
                if player.isPlayingVideo {
                    try? await Task.sleep(for: Self.followInterval)
                } else {
                    await Self.untilPlaybackChanges(player)
                }
            }
        }
    }

    /// Returns when the player starts or stops (observed), after `pausedRecheck` at the latest, or on cancellation.
    private static func untilPlaybackChanges(_ player: any RallyOnlyPlayer) async {
        let (changes, continuation) = AsyncStream<Void>.makeStream()
        withObservationTracking {
            _ = player.isPlayingVideo
        } onChange: {
            continuation.finish()
        }
        let recheck = Task {
            try? await Task.sleep(for: pausedRecheck)
            continuation.finish()
        }
        for await _ in changes {}
        recheck.cancel()
    }

    private func stopFollowing() {
        followTask?.cancel()
        followTask = nil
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
