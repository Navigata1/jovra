import Foundation

/// The processing queue, persisted. Every transition is written to disk before it is acknowledged and
/// then mirrored into the session's analysis facet through the shared `SessionStore` (never the
/// original facet). Opening the store after an app kill re-queues interrupted work at its saved progress.
public actor ProcessingQueueStore {
    public static let fileName = "processing-queue.json"

    private let root: URL
    private let sessions: SessionStore
    /// Only active jobs participate in decisions, bulk updates and overnight requests.
    /// Parked jobs still go to disk in the same file. Session state is the source of
    /// truth on launch, so no second Trash flag has to survive a crash.
    public private(set) var queue: ProcessingQueue
    private var parked: [String: ProcessingJob] = [:]
    private var changing: Set<String> = []
    private var libraryRevision: UInt64 = 0
    private var cleanupPending = false
    private let hasMedia: @Sendable (SessionDocument) async -> Bool
    private var libraryObserver: (@Sendable (String) async -> Void)?

    public func observeLibraryChanges(_ handler: @escaping @Sendable (String) async -> Void) {
        libraryObserver = handler
    }

    init(root: URL, sessions: SessionStore,
         hasMedia: @escaping @Sendable (SessionDocument) async -> Bool = { _ in true }) throws {
        self.hasMedia = hasMedia
        self.root = root
        self.sessions = sessions
        let url = root.appendingPathComponent(Self.fileName)
        var loaded = ProcessingQueue()
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                loaded = try JSONDecoder().decode(ProcessingQueue.self, from: Data(contentsOf: url))
            } catch {
                // Keep the unreadable file for diagnostics and start empty: sessions are untouched and
                // can be queued again.
                let aside = root.appendingPathComponent("processing-queue.unreadable-\(UUID().uuidString).json")
                try FileManager.default.moveItem(at: url, to: aside)
            }
        }
        let interrupted = loaded.jobs.values.contains { job in ProcessingStage.allCases.contains { job[$0].status == .running } }
        loaded.recoverAfterRelaunch()
        queue = loaded
        if interrupted { try Self.write(loaded, to: root) }
    }

    /// Opens the queue at launch: interrupted work is re-queued and the analysis facets are brought in line.
    public static func open(root: URL, sessions: SessionStore,
                            hasMedia: @escaping @Sendable (SessionDocument) async -> Bool = { _ in true }) async throws -> ProcessingQueueStore {
        let store = try ProcessingQueueStore(root: root, sessions: sessions, hasMedia: hasMedia)
        await store.synchronizeFacets()
        return store
    }

    public func job(_ sessionID: String) -> ProcessingJob? { queue.job(sessionID) }

    public func next(under conditions: ProcessingConditions,
                     stages: Set<ProcessingStage> = Set(ProcessingStage.allCases)) -> ProcessingDecision {
        queue.next(under: conditions, stages: stages)
    }

    /// Brings the analysis facets in line with the queue (after a relaunch, a running facet becomes queued).
    public func synchronizeFacets() async {
        if cleanupPending { try? commit(queue) }
        for id in Set(queue.jobs.keys).union(parked.keys) where !changing.contains(id) {
            await reconcile(id)
        }
    }

    /// Close admission before the library waits for the current worker to stop.
    public func beginLibraryChange(_ id: String) async throws {
        guard changing.insert(id).inserted else { throw ProcessingQueueError.unknownSession }
        libraryRevision &+= 1
        park(id)
        await libraryObserver?(id)
    }

    /// Re-read even after a failed write: a rename may already have taken effect.
    public func endLibraryChange(_ id: String) async {
        guard changing.contains(id) else { return }
        await reconcile(id)
        changing.remove(id)
        await libraryObserver?(id)
    }

    private func park(_ id: String) {
        guard queue.job(id) != nil else { return }
        for stage in ProcessingStage.allCases { queue.interrupt(stage, for: id) }
        parked[id] = queue.job(id)
        queue.remove(id)
    }

    private func reconcile(_ id: String) async {
        do {
            let document = try await sessions.load(id)
            let saved = (parked[id] ?? queue.job(id))?.originalSaved == true
            guard await eligible(document, saved: saved) else { park(id); return }
            if let job = parked.removeValue(forKey: id) { queue.restore(job) }
            try? await mirror(id)
        } catch SessionStoreError.notFound {
            park(id)
            if parked.removeValue(forKey: id) != nil {
                // Never re-admit a purged job. Retry a failed cleanup on the
                // next synchronization, write or relaunch.
                cleanupPending = true
                try? commit(queue)
            }
        } catch {
            // Unreadable may be temporary. Preserve the checkpoint but do not run it.
            park(id)
        }
    }

    private func eligible(_ document: SessionDocument, saved: Bool) async -> Bool {
        switch document.original?.state {
        case .trashed, .missing, .archiveOnly: return false
        case .recording, .recovering, .importing: return !saved
        default: break
        }
        guard saved else { return true }
        guard document.recording.mediaAvailable,
              document.recording.segments.contains(where: { $0.finalized && $0.durationMs > 0 }) else { return false }
        return await hasMedia(document)
    }

    public func enqueue(_ sessionID: String, originalSaved: Bool) async throws {
        // A pending request can precede its first media. A save acknowledgement
        // requires a playable original, including when a parked job returns.
        while true {
            let revision = libraryRevision
            let saved = originalSaved || (parked[sessionID] ?? queue.job(sessionID))?.originalSaved == true
            guard !changing.contains(sessionID),
                  let document = try? await sessions.load(sessionID),
                  await eligible(document, saved: saved) else { return }
            if revision == libraryRevision { break }
        }
        if let job = parked.removeValue(forKey: sessionID) { queue.restore(job) }
        try await apply(sessionID) { $0.enqueue(sessionID, originalSaved: originalSaved) }
    }

    public func start(_ stage: ProcessingStage, for sessionID: String, under conditions: ProcessingConditions) async throws {
        try await apply(sessionID) { try $0.start(stage, for: sessionID, under: conditions) }
    }

    public func report(_ stage: ProcessingStage, for sessionID: String, progress: Double) async throws {
        // Progress reports do not change the facet's state, so only the queue file is written.
        var next = queue
        try next.report(stage, for: sessionID, progress: progress)
        try commit(next)
    }

    public func complete(_ stage: ProcessingStage, for sessionID: String) async throws {
        try await apply(sessionID) { try $0.complete(stage, for: sessionID) }
    }

    public func fail(_ stage: ProcessingStage, for sessionID: String, reason: ProcessingReason) async throws {
        try await apply(sessionID) { try $0.fail(stage, for: sessionID, reason: reason) }
    }

    public func markUnavailable(_ stage: ProcessingStage, for sessionID: String, reason: ProcessingReason) async throws {
        try await apply(sessionID) { try $0.markUnavailable(stage, for: sessionID, reason: reason) }
    }

    /// Marks every queued `stage` unavailable (nothing in this build can run it), whatever holds are in
    /// force, and mirrors each changed session's analysis facet.
    public func markQueuedUnavailable(_ stage: ProcessingStage, reason: ProcessingReason) async throws {
        var next = queue
        let changed = next.markQueuedUnavailable(stage, reason: reason)
        guard !changed.isEmpty else { return }
        try commit(next)
        for sessionID in changed { try await mirror(sessionID) }
    }

    public func pauseAnalysis(for sessionID: String) async throws {
        try await apply(sessionID) { try $0.pauseAnalysis(for: sessionID) }
    }

    public func resumeAnalysis(for sessionID: String) async throws {
        try await apply(sessionID) { try $0.resumeAnalysis(for: sessionID) }
    }

    public func retry(_ stage: ProcessingStage, for sessionID: String) async throws {
        try await apply(sessionID) { try $0.retry(stage, for: sessionID) }
    }

    /// Puts a running stage back in the queue at its saved progress (the app is leaving the foreground
    /// on a path that cannot continue in the background).
    public func interrupt(_ stage: ProcessingStage, for sessionID: String) async throws {
        guard queue.job(sessionID)?[stage].status == .running else { return }
        var next = queue
        next.interrupt(stage, for: sessionID)
        try commit(next)
        try await mirror(sessionID)
    }

    public func updateBackup(_ readiness: ProcessingConditions.BackupReadiness) throws {
        var next = queue
        next.updateBackup(readiness)
        if next != queue { try commit(next) }
    }

    private func apply(_ sessionID: String, _ change: (inout ProcessingQueue) throws -> Void) async throws {
        var next = queue
        try change(&next)
        try commit(next)
        try await mirror(sessionID)
    }

    private func commit(_ next: ProcessingQueue) throws {
        var persisted = next
        for job in parked.values { persisted.restore(job) }
        try Self.write(persisted, to: root)
        cleanupPending = false
        queue = next
    }

    private func mirror(_ sessionID: String) async throws {
        guard let job = queue.job(sessionID) else { return }
        do {
            let status = job.analysisFacet
            try await sessions.updateAnalysisStatus(sessionID, state: status.state, reason: status.reason)
        } catch SessionStoreError.notFound {
            // The session was deleted; the queue entry goes with it.
            var next = queue
            next.remove(sessionID)
            try commit(next)
        }
    }

    private static func write(_ queue: ProcessingQueue, to root: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try encoder.encode(queue).write(to: root.appendingPathComponent(fileName), options: .atomic)
        try DurableDirectory.synchronize(root)
    }
}
