import Foundation
import JovraCore
import JovraMedia
import Observation
import os

/// The app adapter around `ProcessingQueueStore` (spec: ProcessingQueue). It runs one stage at a time,
/// only while capture is idle, at thermal state fair or better and (for analysis) not on Low Power Mode
/// without a charger. Every decision and transition is the pure queue's, and what may happen outside the
/// foreground is `ProcessingBackgroundPolicy`'s; this type only does the work, reports progress and
/// reacts to the device. Backups are left to the archive service.
@MainActor @Observable
final class ProcessingScheduler {
    static let shared = ProcessingScheduler(launch: .current, library: LocalCaptureLibraryKey.defaultValue)

    /// What the scheduler is waiting for.
    enum Availability: Equatable { case starting, ready, unavailable }

    private(set) var availability = Availability.starting
    private(set) var jobs: [String: ProcessingJob] = [:]
    private(set) var hold: ProcessingHold?
    /// False on the iOS 18 path (or when the system refuses a continued-processing task): work stops
    /// when JOVRA leaves the foreground, and the screen says so.
    private(set) var continuesInBackground = ProcessingBackgroundTasks.supportsContinuedProcessing
    var conditions: ProcessingConditions {
        // Capture can start before its notification reaches the main actor.
        var snapshot = monitor.conditions
        snapshot.captureActive = captureActive()
        return snapshot
    }

    private struct Running {
        var session: String
        var stage: ProcessingStage
        var task: Task<Void, Never>
    }

    @ObservationIgnored private let library: LocalCaptureLibrary?
    @ObservationIgnored private let analyzers: [any SessionAnalyzer]
    @ObservationIgnored private let monitor: ProcessingConditionsMonitor
    @ObservationIgnored private var store: ProcessingQueueStore?
    @ObservationIgnored private var running: Running?
    /// Cleared by a pause arriving while the store is still committing the start.
    @ObservationIgnored private var startingAnalysis: String?
    @ObservationIgnored var captureActive: () -> Bool = { CaptureActivity.app.isActive }
    @ObservationIgnored private var pumping = false
    @ObservationIgnored private var pumpRequested = false
    @ObservationIgnored private var activation: Task<Void, Never>?
    @ObservationIgnored private var idleWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var inBackground = false
    @ObservationIgnored private var overnightActive = false
    /// The overnight task has been asked for during this stay in the background.
    @ObservationIgnored private var overnightRequested = false
    /// Submits the overnight `BGProcessingTask` request (replaced in unit tests, which cannot submit one).
    @ObservationIgnored var submitOvernightRequest: @MainActor () -> Void = { ProcessingBackgroundTasks.scheduleOvernight() }
    @ObservationIgnored private let log = Logger(subsystem: "com.islanddevcrew.jovra", category: "processing")
    private static let scheduledStages: Set<ProcessingStage> = [.prepareReplay, .analyze]

    init(launch: LaunchConfiguration, library: LocalCaptureAvailability) {
        if case .ready(let library) = library { self.library = library } else { self.library = nil }
        analyzers = AnalyzerRegistry.registered(for: launch, library: library)
        monitor = ProcessingConditionsMonitor(launch: launch)
    }

    /// Opens the persisted queue and starts watching the device. Safe to call more than once.
    func activate() async {
        if let activation { return await activation.value }
        let task = Task { await open() }
        activation = task
        await task.value
    }

    private func open() async {
        guard let library else { availability = .unavailable; return }
        do {
            store = try await library.processing()
        } catch {
            log.error("processing queue unavailable: \(String(describing: error), privacy: .public)")
            availability = .unavailable
            return
        }
        await store?.observeLibraryChanges { [weak self] id in
            await self?.libraryChanged(id)
        }
        monitor.onChange = { [weak self] conditions in self?.conditionsChanged(conditions) }
        monitor.onBackground = { [weak self] background in self?.backgroundChanged(background) }
        monitor.start()
        inBackground = monitor.isInBackground
        try? await store?.updateBackup(monitor.conditions.backup)
        await markUnanalyzable()
        await refreshAll()
        availability = .ready
        pump()
    }

    func job(_ session: SessionID) -> ProcessingJob? { jobs[session.rawValue] }

    // MARK: Player actions

    /// Queues a saved session (after capture or import). Idempotent.
    func enqueue(_ session: SessionID, originalSaved: Bool = true) async {
        await activate()
        guard let store else { return }
        do {
            try await store.enqueue(session.rawValue, originalSaved: originalSaved)
            try await store.updateBackup(monitor.conditions.backup)
        } catch { log.error("enqueue failed: \(String(describing: error), privacy: .public)") }
        await markUnanalyzable()
        await refresh(session.rawValue)
        pump()
    }

    @discardableResult
    func pauseAnalysis(_ session: SessionID) async -> Bool {
        guard let store else { return false }
        if startingAnalysis == session.rawValue { startingAnalysis = nil }
        let task = running.flatMap { $0.session == session.rawValue && $0.stage == .analyze ? $0.task : nil }
        task?.cancel()
        // A pause is a durable player action, not a cancellation reason. The store
        // accepts it from running or queued, and interrupt never requeues paused work.
        do { try await store.pauseAnalysis(for: session.rawValue) }
        catch { log.error("Could not write analysis pause or its session status") }
        await task?.value
        await refresh(session.rawValue)
        pump()
        return job(session)?.analyze.status == .paused
    }

    func resumeAnalysis(_ session: SessionID) async {
        guard let store else { return }
        try? await store.resumeAnalysis(for: session.rawValue)
        await markUnanalyzable()
        await refresh(session.rawValue)
        pump()
    }

    func retryAnalysis(_ session: SessionID) async {
        guard let store else { return }
        try? await store.retry(.analyze, for: session.rawValue)
        await markUnanalyzable()
        await refresh(session.rawValue)
        pump()
    }

    /// The overnight task: runs the queue in the background until nothing is running and nothing can
    /// start, then asks for another run if work is still left (a hold, for example).
    func runOvernight() async {
        // Set before opening the queue: a system launch for this task starts in the background.
        overnightActive = true
        overnightRequested = false
        await activate()
        await drain()
        overnightActive = false
        requestOvernightIfNeeded()
    }

    /// The overnight task's time ran out: the running stage stops at its saved progress and nothing
    /// new starts until JOVRA returns to the foreground or the next overnight run.
    func overnightExpired() {
        overnightActive = false
        interruptRunning()
    }

    /// Waits until nothing is running and nothing can start.
    private func drain() async {
        pump()
        guard running != nil || pumping else { return }
        await withCheckedContinuation { idleWaiters.append($0) }
    }

    /// Stops the running stage at its saved progress (the continued-processing task ran out of time).
    func interruptRunning() {
        running?.task.cancel()
    }

    private var policy: ProcessingBackgroundPolicy {
        ProcessingBackgroundPolicy(inBackground: inBackground, continuesInBackground: continuesInBackground,
                                   overnightActive: overnightActive)
    }

    // MARK: Scheduling

    private func pump() {
        guard availability != .unavailable, running == nil, let store else { return }
        guard !pumping else { pumpRequested = true; return }
        pumping = true
        Task {
            // Re-checked on every turn: JOVRA may leave the foreground while a decision is being made.
            while running == nil, policy.mayStart {
                pumpRequested = false
                let snapshot = conditions
                let decision = await store.next(under: snapshot, stages: Self.scheduledStages)
                // An enqueue or a capture ending can invalidate even an idle/held result.
                if pumpRequested || snapshot != conditions { continue }
                guard case .run(let stage, let session) = decision else {
                    if case .hold(let reason) = decision { hold = reason } else { hold = nil }
                    break
                }
                hold = nil
                let started = await begin(stage, session, store: store)
                if !started && !pumpRequested && snapshot == conditions { break }
            }
            pumping = false
            requestOvernightIfNeeded()
            notifyIdleIfSettled()
        }
    }

    /// With no analyzer registered nothing in this build can analyse: every queued analysis says so with
    /// its reason at once, whatever hold is in force, instead of looking as if it were only waiting.
    private func markUnanalyzable() async {
        guard analyzers.isEmpty, let store else { return }
        do {
            try await store.markQueuedUnavailable(.analyze, reason: .noAnalyzerRegistered)
        } catch {
            log.error("marking analysis unavailable failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Asks for the overnight task once per stay in the background, after any interrupted stage has
    /// settled back into the queue (the cached jobs are refreshed before `running` is cleared).
    private func requestOvernightIfNeeded() {
        guard !overnightRequested, policy.needsOvernight(running: running != nil || pumping, jobs: jobs.values) else { return }
        overnightRequested = true
        submitOvernightRequest()
    }

    /// Starts `stage`; returns false when nothing more should be tried now.
    private func begin(_ stage: ProcessingStage, _ session: String, store: ProcessingQueueStore) async -> Bool {
        if stage == .analyze, analyzers.isEmpty {
            // Honest by default: with nothing registered the stage says so instead of pretending.
            do { try await store.markUnavailable(.analyze, for: session, reason: .noAnalyzerRegistered) } catch { return false }
            await refresh(session)
            return true
        }
        guard policy.mayStart else { return false }
        startingAnalysis = stage == .analyze ? session : nil
        defer { startingAnalysis = nil }
        do {
            try await store.start(stage, for: session, under: conditions)
        } catch ProcessingQueueError.held(let reason) {
            hold = reason
            return false
        } catch ProcessingQueueError.invalidTransition(_, .paused) {
            // The player paused the selected job before the start reached the store.
            await refresh(session)
            return true
        } catch is ProcessingQueueError {
            return false
        } catch {
            // The store commits the queue before mirroring the status into the
            // session. Only a committed start can proceed to the worker below.
            guard await store.job(session)?[stage].status == .running else {
                log.error("Could not persist processing start")
                return false
            }
            log.warning("Processing started but its session status could not be mirrored")
        }
        await refresh(session)
        guard let state = jobs[session]?[stage], state.status == .running else { return true }
        // Selection, persistence and refresh can all suspend. Never start a worker on
        // a stale foreground, capture, thermal, power or player decision.
        guard policy.mayStart, ProcessingQueue.hold(for: stage, under: conditions) == nil,
              stage != .analyze || startingAnalysis == session else {
            do { try await store.interrupt(stage, for: session) }
            catch { log.error("Could not write interruption or its session status") }
            // The queue can already be committed when its session mirror fails.
            // Refresh even then so overnight planning sees the waiting job.
            await refresh(session)
            return jobs[session]?[stage].status != .running
        }
        let saved = state.progress
        let attempt = state.attempts
        let task = Task<Void, Never> { [weak self] in
            await self?.perform(stage, session, from: saved, attempt: attempt, store: store)
        }
        running = Running(session: session, stage: stage, task: task)
        if stage == .analyze { ProcessingBackgroundTasks.beginContinuedProcessing(for: SessionID(rawValue: session), scheduler: self) }
        return true
    }

    private func perform(_ stage: ProcessingStage, _ session: String, from saved: Double, attempt: Int,
                         store: ProcessingQueueStore) async {
        let report: @Sendable (Double) async throws -> Void = { [weak self] progress in
            try Task.checkCancellation()
            try await store.report(stage, for: session, progress: progress)
            await self?.progressed(session, stage)
        }
        do {
            try Task.checkCancellation()
            guard policy.mayStart, ProcessingQueue.hold(for: stage, under: conditions) == nil else {
                throw CancellationError()
            }
            switch stage {
            case .prepareReplay:
                guard let library else { throw PrepareReplayStage.Failure(reason: .originalMissing) }
                try await PrepareReplayStage.run(SessionID(rawValue: session), library: library, from: saved, report: report)
            case .analyze:
                try await runAnalyzers(session, from: saved, attempt: attempt, report: report)
            case .backup:
                break
            }
            try Task.checkCancellation()
            try await store.complete(stage, for: session)
        } catch {
            await settle(stage, session, after: error, store: store)
        }
        await finish(session)
    }

    /// Analyzers run in order; the stage's progress spans them evenly, so a saved resume point maps back
    /// to an analyzer and its own progress.
    private func runAnalyzers(_ session: String, from saved: Double, attempt: Int,
                              report: @escaping @Sendable (Double) async throws -> Void) async throws {
        let count = Double(analyzers.count)
        let start = min(analyzers.count - 1, Int((saved * count).rounded(.down)))
        for index in start..<analyzers.count {
            let local = index == start ? saved * count - Double(index) : 0
            try await analyzers[index].analyze(SessionID(rawValue: session), attempt: attempt, from: local) { progress in
                try await report((Double(index) + progress) / count)
            }
        }
    }

    private func settle(_ stage: ProcessingStage, _ session: String, after error: any Error, store: ProcessingQueueStore) async {
        let cancelled = error is CancellationError || Task.isCancelled
        if cancelled {
            try? await store.interrupt(stage, for: session)
        } else {
            let reason = (error as? PrepareReplayStage.Failure)?.reason ?? .analyzerFailed
            log.error("\(stage.rawValue, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            try? await store.fail(stage, for: session, reason: reason)
        }
    }

    private func finish(_ session: String) async {
        await refresh(session)
        let stage = running?.stage
        running = nil
        if stage == .analyze { ProcessingBackgroundTasks.endContinuedProcessing(success: jobs[session]?.analyze.status == .done) }
        pump()
    }

    private func progressed(_ session: String, _ stage: ProcessingStage) async {
        await refresh(session)
        if stage == .analyze, let progress = jobs[session]?.analyze.progress {
            ProcessingBackgroundTasks.updateContinuedProcessing(progress: progress)
        }
    }

    /// Admission closes before Trash or purge touches the files. Drain only this
    /// worker. The second notification follows the durable library change.
    private func libraryChanged(_ id: String) async {
        if startingAnalysis == id { startingAnalysis = nil }
        if let worker = running, worker.session == id {
            worker.task.cancel()
            await worker.task.value
        }
        await refresh(id)
        if jobs[id] != nil {
            try? await store?.updateBackup(monitor.conditions.backup)
            await markUnanalyzable()
            await refresh(id)
        }
        pump()
    }

    private func conditionsChanged(_ conditions: ProcessingConditions) {
        if let running, ProcessingQueue.hold(for: running.stage, under: conditions) != nil { interruptRunning() }
        Task {
            try? await store?.updateBackup(conditions.backup)
            await refreshAll()
            pump()
        }
    }

    /// Leaving JOVRA: the policy decides whether the running stage stops; an interrupted stage settles
    /// asynchronously and `finish` then asks for the overnight task. Nothing new starts in the background.
    func backgroundChanged(_ background: Bool) {
        inBackground = background
        if background {
            if policy.interruptsOnLeaving(running: running?.stage) {
                interruptRunning()
            } else {
                requestOvernightIfNeeded()
            }
        } else {
            overnightRequested = false
            pump()
        }
    }

    /// The system declined a continued-processing task: this run behaves like the iOS 18 path.
    func continuedProcessingRefused() { continuesInBackground = false }

    private func refresh(_ session: String) async {
        jobs[session] = await store?.job(session)
    }

    private func refreshAll() async {
        if let store { jobs = await store.queue.jobs }
    }

    private func notifyIdleIfSettled() {
        guard running == nil, !pumping else { return }
        let waiters = idleWaiters
        idleWaiters = []
        waiters.forEach { $0.resume() }
    }
}
