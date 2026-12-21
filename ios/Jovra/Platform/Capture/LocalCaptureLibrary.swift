import AVFoundation
import Foundation
import os
import JovraCore
import JovraVision
import JovraMedia

/// The first core flow records a singles match. Players remain caller-supplied, with unknown
/// handedness/backhand available rather than inferred profile facts.
struct CaptureSessionSeed: Sendable {
    var title: String
    var players: [SessionPlayer]
    var format: SessionMatchFormat
    var toss: SessionToss
}

enum LocalCaptureLibraryError: Error { case invalidSinglesSetup, unsupportedSource }

struct StartupRecoverySummary: Equatable, Sendable {
    var recovered = 0
    var partiallyRecovered = 0
    var refused = 0
    var scanFailed = false
    /// What each recording adopted at this launch kept and lost, for the recovered-recording sheet.
    var reports: [RecoveredCaptureReport] = []
}

/// One recording reconciled after the app stopped unexpectedly: what was saved, the gaps the journal and the
/// scanner recorded, and, for a partial recovery, every segment that could not be kept and why.
struct RecoveredCaptureReport: Equatable, Sendable, Identifiable {
    var id: String
    var title: String
    var savedThroughMs: Int
    var gaps: [SessionGap]
    var outcome: SessionRecoveryReportOutcome
    var unrecoverable: [SessionRecoveryReportUnrecoverableItem]
    var truncatedSegments: Int

    init?(_ document: SessionDocument) {
        guard let report = document.recording.recovery else { return nil }
        id = document.id
        title = document.title
        savedThroughMs = report.savedThroughMs ?? document.recording.segments.map { $0.startMs + $0.durationMs }.max() ?? 0
        gaps = document.recording.gaps
        outcome = report.outcome
        unrecoverable = report.unrecoverable ?? []
        truncatedSegments = report.truncatedSegmentIds?.count ?? 0
    }
}

/// One app-local service owns one SessionStore actor. Reopening with a root is a system-boundary
/// injection for tests; production consumers will share the environment key's single instance.
actor LocalCaptureLibrary: RecordingSink {
    private let root: URL
    private var startupRecovery: Task<StartupRecoverySummary, Never>?
    // Never scan a journal opened by this process, including one created while scanning awaits I/O.
    private var capturesStartedHere: Set<String> = []
    private let store: SessionStore
    private let media: MediaLibrary
    /// Sample or fixture content a harness launch asked for, put in before anything reads the library.
    private let launchSeed: LibraryLaunchSeed?
    // A relaunch can occur between durable recovery and queue admission. Keep processing
    // candidates separate from the list of recoveries to announce for the first time.
    private enum RecoveredMedia {
        case verified(MediaAdoptionWitness)
        case previousLaunch
    }
    private var recoveredForProcessing: [String: RecoveredMedia] = [:]
    private var processingQueue: Task<ProcessingQueueStore, any Error>?

    init(root: URL, launchSeed: LibraryLaunchSeed? = nil,
         writeFault: (@Sendable (SessionWriteCheckpoint) throws -> Void)? = nil) throws {
        self.root = root
        let store = try SessionStore(root: root, writeFault: writeFault)
        self.store = store
        media = MediaLibrary(store: store)
        self.launchSeed = launchSeed
    }

    func createCapture(_ seed: CaptureSessionSeed, mode: SessionRecordingMode) async throws -> SessionID {
        guard mode == .camera || mode == .simulatorFixture else { throw LocalCaptureLibraryError.unsupportedSource }
        guard seed.players.count == 2, Set(seed.players.map(\.id)).count == 2,
              seed.players.allSatisfy({ !$0.id.isEmpty && !$0.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.displayName.unicodeScalars.count <= 60 }),
              seed.players.contains(where: { $0.id == seed.toss.firstServer }),
              seed.toss.startingEnds.A.rawValue != seed.toss.startingEnds.B.rawValue,
              !seed.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, seed.title.unicodeScalars.count <= 120 else {
            throw LocalCaptureLibraryError.invalidSinglesSetup
        }
        let id = SessionID(rawValue: UUID().uuidString)
        let now = Date.now.ISO8601Format()
        let document = SessionDocument(
            schemaVersion: .current, id: id.rawValue, sport: .value, createdAt: now, updatedAt: now,
            title: seed.title, sample: mode == .simulatorFixture ? .init(synthetic: true, generator: "JOVRAFixtureCamera") : nil,
            sessionKind: .match, capturePurpose: .match, players: seed.players,
            sides: .init(A: [seed.players[0].id], B: [seed.players[1].id]),
            match: .init(format: seed.format, toss: seed.toss, log: []),
            recording: .init(mode: mode, segments: [], gaps: [], microphone: .notRequested, mediaAvailable: false),
            marks: [], annotations: [], analysis: .init(state: .notRequested, runs: []), review: .init(state: .notStarted),
            archive: .init(state: .localOnly), storage: .init(originals: .onDevice, includeInDeviceBackup: false),
            exports: [], original: .init(state: .recording)
        )
        capturesStartedHere.insert(id.rawValue)
        try await store.create(document)
        return id
    }

    func load(_ id: SessionID) async throws -> SessionDocument { try await store.load(id.rawValue) }

    /// The processing queue (T27) shares this library's root and its single SessionStore, so analysis
    /// facets are written by the same actor as every other session write.
    func processing() async throws -> ProcessingQueueStore {
        // One opening task, so two callers arriving together never open the queue twice.
        if let processingQueue { return try await processingQueue.value }
        let task = Task {
            _ = await reconcileAtStartup()
            let queue = try await ProcessingQueueStore.open(root: root, sessions: store) { [media] document in
                await media.hasProcessingOriginals(document)
            }
            for (id, media) in recoveredForProcessing.sorted(by: { $0.key < $1.key }) {
                do {
                    try await enqueueRecovery(id, media: media, in: queue)
                } catch {
                    // One failed admission must not disable the queue for every other session.
                    Logger(subsystem: "com.islanddevcrew.jovra", category: "processing")
                        .error("Recovered recording could not be queued. Retry at next launch.")
                }
            }
            recoveredForProcessing.removeAll()
            return queue
        }
        processingQueue = task
        return try await task.value
    }

    private func enqueueRecovery(_ id: String, media: RecoveredMedia, in queue: ProcessingQueueStore) async throws {
        let job = await queue.job(id)
        guard job?.originalSaved != true else { return }
        let document = try await store.load(id)
        guard Self.isPlayableRecovery(document) else { return }
        // A waiting job only gains the save acknowledgment. Never restart a previous
        // analysis if the queue file was lost.
        if job == nil, let analysis = document.analysis, analysis.state != .notRequested { return }
        let folder = try await store.sessionDirectory(id)
        let witness: MediaAdoptionWitness
        switch media {
        case .verified(let current): witness = current
        case .previousLaunch:
            witness = try await .recheckRecoveredOriginals(document.recording.segments, in: folder)
        }
        // The player might have trashed or replaced the session while the files were read.
        let latest = try await store.load(id)
        guard Self.isPlayableRecovery(latest), latest.recording == document.recording else { return }
        try witness.verify(in: folder)
        try await queue.enqueue(id, originalSaved: true)
    }

    /// The folder JovraVision keeps one session's analysis in (observations, checkpoints, run log). It sits
    /// beside the session folders, never inside them, and goes when the session is deleted.
    func analysisFolder(_ id: SessionID) -> URL {
        root.appendingPathComponent("analysis", isDirectory: true).appendingPathComponent(id.rawValue, isDirectory: true)
    }

    /// The player's verdicts on the session's hits. Outside `analysis`, which a new run may empty.
    func hitReviewFile(_ id: SessionID) -> URL {
        root.appendingPathComponent("hit-reviews", isDirectory: true).appendingPathComponent(id.rawValue + ".json")
    }

    /// The session's saved recording as JovraVision reads it: every finalized segment on the session timeline.
    func analysisSources(_ id: SessionID) async throws -> [RecordingWindowReader.Source] {
        let document = try await store.load(id.rawValue)
        var sources: [RecordingWindowReader.Source] = []
        for segment in document.recording.segments.filter(\.finalized).sorted(by: { $0.index < $1.index }) {
            let url = try await media.fileURL(sessionID: id.rawValue, relativePath: segment.file.path)
            sources.append(.init(url: url, startMs: segment.startMs, durationMs: segment.durationMs))
        }
        return sources
    }

    func recordingFolder(_ id: SessionID) async throws -> URL {
        try await media.recordingFolder(sessionID: id.rawValue)
    }

    /// Where Replay keeps the session's frame-step proxies: its `cache/` folder (never backed up), so purging the
    /// session deletes them with it.
    func proxyFolder(_ id: SessionID) async throws -> URL {
        try await media.recordingFolder(sessionID: id.rawValue).appendingPathComponent("cache", isDirectory: true)
    }

    func fileURL(_ id: SessionID, relativePath: String) async throws -> URL {
        try await media.fileURL(sessionID: id.rawValue, relativePath: relativePath)
    }

    /// Library and processing cards use the same local file and display angle as Replay.
    /// Only the URL lookup needs library isolation. Create and consume the AVAsset off the actor.
    nonisolated func poster(_ id: SessionID, relativePath: String, savedRotation: SessionSegmentRotationDegrees?,
                            time: CMTime, maximumSize: CGSize) async throws -> CGImage {
        let url = try await fileURL(id, relativePath: relativePath)
        let asset = try await ImportRotation.presentationAsset(AVURLAsset(url: url), saved: savedRotation)
        try Task.checkCancellation()
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = maximumSize
        return try await generator.image(at: time).image
    }

    func sessions(_ query: SessionQuery = .init()) async throws -> [JovraCore.SessionSummary] {
        _ = await reconcileAtStartup()
        return try await store.list(query)
    }

    /// Installs the demo library through the same store actor as every other session write (T18, "Explore a demo").
    /// Sample sessions already there are kept as they are.
    func installSampleContent(_ content: SampleContent) async throws {
        try await content.install(into: store)
    }

    func reconcileAtStartup() async -> StartupRecoverySummary {
        if let startupRecovery { return await startupRecovery.value }
        let task = Task { await runStartupRecovery() }
        startupRecovery = task
        return await task.value
    }

    private func runStartupRecovery() async -> StartupRecoverySummary {
        let scanner = RecoveryScanner(root: root)
        var summary = StartupRecoverySummary()
        if let launchSeed {
            do { try await seed(launchSeed) } catch { summary.scanFailed = true }
        }
        do { try await store.discardAbandonedFilesImports() } catch { summary.scanFailed = true }
        do {
            let candidates = try await scanner.scan { id in try await self.isStartupRecoveryCandidate(id) }
            summary.refused = await scanner.refusals.count
            for candidate in candidates {
                do {
                    guard let witness = await scanner.adoptionWitness(for: candidate.sessionID) else {
                        summary.refused += 1
                        continue
                    }
                    let adopted = try await store.reconcileCaptureRecovery(
                        candidate.recording, marks: candidate.marks, original: candidate.original,
                        for: candidate.sessionID, verifyOriginals: witness.verify)
                    // A verified partial can be unchanged after a crash before enqueue.
                    recoveredForProcessing[candidate.sessionID] = .verified(witness)
                    if adopted {
                        if candidate.original.state == .partial {
                            summary.partiallyRecovered += 1
                        } else {
                            summary.recovered += 1
                        }
                        if let report = try? await RecoveredCaptureReport(store.load(candidate.sessionID)) {
                            summary.reports.append(report)
                        }
                    }
                } catch {
                    summary.refused += 1
                }
            }
        } catch {
            summary.scanFailed = true
        }
        return summary
    }

    private func isStartupRecoveryCandidate(_ id: String) async throws -> Bool {
        guard !capturesStartedHere.contains(id) else { return false }
        let document = try await store.load(id)
        if SessionStore.canReconcileCapture(document) { return true }
        // Completed recoveries no longer need a journal scan or a second notification.
        if Self.isPlayableRecovery(document) { recoveredForProcessing[id] = .previousLaunch }
        return false
    }

    private static func isPlayableRecovery(_ document: SessionDocument) -> Bool {
        let recording = document.recording
        guard recording.mode == .camera || recording.mode == .simulatorFixture,
              recording.mediaAvailable, document.storage.originals == .onDevice,
              recording.segments.contains(where: \.finalized) else { return false }
        return switch (document.original?.state, recording.recovery?.outcome) {
        case (.saved, .complete), (.savedWithGaps, .complete), (.partial, .partial): true
        default: false
        }
    }

    /// Withdrawn consent or a discarded take: the player confirmed, so the whole session folder, originals
    /// and journal included, goes through the store's own Trash and confirmed purge.
    func deleteCapture(_ id: SessionID) async throws {
        try await trash(id)
        try await purge(id)
    }

    /// What JOVRA keeps beside a session folder goes when the session does.
    private func removeDerivedFiles(_ id: SessionID) throws {
        for url in [analysisFolder(id), hitReviewFile(id)] where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    // MARK: Library (T20)

    /// Every session the library shows, those in Trash and the documents set aside in quarantine. Read from the
    /// session folders on every call (the index is a disposable cache), so a lost index hides nothing.
    func libraryEntries() async throws -> LibrarySnapshot {
        _ = await reconcileAtStartup()
        var entries: [LibraryEntry] = [], trashed: [LibraryEntry] = []
        for summary in try await store.list(.init(includeTrashed: true)) {
            // A document that changed under us since the listing is skipped; the next read sees it.
            guard let document = try? await store.load(summary.id) else { continue }
            let entry = LibraryEntry(document: document, bytes: try? await bytes(of: summary.id))
            if document.original?.state == .trashed { trashed.append(entry) } else { entries.append(entry) }
        }
        let quarantined = (try? await store.quarantinedSessions()) ?? []
        return LibrarySnapshot(entries: entries, trashed: trashed, quarantined: quarantined)
    }

    /// Moves a session to Trash; its video and every other facet stay until a confirmed purge (story 129).
    func trash(_ id: SessionID) async throws {
        try await changeLibrary(id) { try await store.trash(id.rawValue) }
    }

    /// Undo and Restore: the session comes back with the exact original state it had.
    func restore(_ id: SessionID) async throws {
        try await changeLibrary(id) { try await store.restoreFromTrash(id.rawValue) }
    }

    /// Permanently deletes a trashed session after the player confirmed the dialog that states its scope.
    func purge(_ id: SessionID) async throws {
        try await changeLibrary(id) {
            let confirmation = try await store.purgeConfirmation(for: id.rawValue)
            try await store.purge(id.rawValue, confirmation: confirmation)
            try removeDerivedFiles(id)
        }
    }

    /// A damaged queue must never prevent someone withdrawing consent. When
    /// processing is available, drain the worker before moving or deleting files.
    private func changeLibrary(_ id: SessionID, perform: () async throws -> Void) async throws {
        let queue = try? await processing()
        try await queue?.beginLibraryChange(id.rawValue)
        do {
            try await perform()
        } catch {
            await queue?.endLibraryChange(id.rawValue)
            throw error
        }
        await queue?.endLibraryChange(id.rawValue)
    }

    /// Measures without creating anything: listing the library never writes to a session folder.
    private func bytes(of id: String) async throws -> SessionBytes {
        let folder = try await store.sessionDirectory(id)
        func count(_ url: URL, optionalFolder: Bool = false) throws -> Int64 {
            let attributes: [FileAttributeKey: Any]
            do {
                attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            } catch let error as CocoaError where optionalFolder && [.fileReadNoSuchFile, .fileNoSuchFile].contains(error.code) {
                return 0
            }
            switch attributes[.type] as? FileAttributeType {
            case .typeRegular? where !optionalFolder:
                guard let size = attributes[.size] as? NSNumber else { throw CocoaError(.fileReadUnknown) }
                return size.int64Value
            case .typeDirectory?:
                return try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil).reduce(0) { $0 + (try count($1)) }
            default: throw CocoaError(.fileReadUnknown) // Refuse redirected or unexpected media entries.
            }
        }
        return SessionBytes(originals: try count(folder.appendingPathComponent("originals"), optionalFolder: true),
                            cache: try count(folder.appendingPathComponent("cache"), optionalFolder: true),
                            exports: try count(folder.appendingPathComponent("exports"), optionalFolder: true))
    }

    private func seed(_ seed: LibraryLaunchSeed) async throws {
        switch seed {
        case .sample(let library):
            try await SampleContent(library: library).install(into: store)
        case .facets:
            for document in LibraryFixtures.facetSessions() where (try? await store.load(document.id)) == nil {
                try await store.create(document)
            }
            try await store.trash(LibraryFixtures.trashedID)
            let quarantined = try await store.quarantinedSessions().contains { $0.sessionID == LibraryFixtures.quarantinedID }
            if !quarantined {
                let folder = root.appendingPathComponent("sessions/\(LibraryFixtures.quarantinedID)", isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try LibraryFixtures.unreadableDocument.write(to: folder.appendingPathComponent("session.json"), options: .atomic)
            }
            // Sets the unreadable document aside now, before the recovery scan reads the folders.
            _ = try await store.rebuildIndex()
        case .library200:
            for document in LibraryFixtures.library200Sessions() where (try? await store.load(document.id)) == nil {
                try await store.create(document)
            }
        }
    }

    func importFile(_ source: URL, playerName: String, importingAgain permission: FilesImportFingerprint? = nil) async throws -> SessionID {
        let id = try await FilesImportService(store: store).importVideo(source, playerName: playerName, importingAgain: permission)
        return SessionID(rawValue: id)
    }

    func importMatch(_ source: URL, setup: FilesImportMatchSetup, importingAgain permission: FilesImportFingerprint? = nil) async throws -> SessionID {
        let id = try await FilesImportService(store: store).importMatch(source, setup: setup, importingAgain: permission)
        return SessionID(rawValue: id)
    }

    /// Import picked videos one by one (T26). Progress arrives per item; one bad file never fails the batch.
    func runImport(_ items: [ImportItem], intent: ImportIntent,
                   availability: any ImportSourceAvailability = SystemImportSourceAvailability(),
                   progress: @escaping @Sendable (ImportItem.ID, ImportItemPhase) async -> Void) async -> ImportReport {
        await ImportPipeline(store: store, availability: availability).run(items, intent: intent, progress: progress)
    }

    func importAnyway(_ duplicate: FilesImportDuplicate) async throws -> SessionID {
        SessionID(rawValue: try await ImportPipeline(store: store).importAnyway(duplicate))
    }

    func openExisting(_ duplicate: FilesImportDuplicate) async throws -> SessionID {
        SessionID(rawValue: try await ImportPipeline(store: store).openExisting(duplicate))
    }

    func discardHeldImport(_ duplicate: FilesImportDuplicate) async {
        await ImportPipeline(store: store).discard(duplicate)
    }

    func rotateImport(_ id: SessionID) async throws -> SessionSegmentRotationDegrees {
        try await store.rotateImportedVideo(id.rawValue)
    }

    func verifyExistingDuplicate(_ duplicate: FilesImportDuplicate) async throws -> SessionID {
        let id = try await FilesImportService(store: store).verifyExistingDuplicate(duplicate)
        return SessionID(rawValue: id)
    }

    func appendReviewedPoint(winner: Side, startMs: Int, endMs: Int, for id: SessionID) async throws -> SessionPointEvent {
        try await store.appendReviewedPoint(winner: winner, startMs: startMs, endMs: endMs, for: id.rawValue)
    }

    func correctReviewedWinner(pointID: String, winner: Side, for id: SessionID) async throws -> SessionPointEvent {
        try await store.correctReviewedWinner(pointID: pointID, winner: winner, for: id.rawValue)
    }

    func exportClip(_ id: SessionID, range: MediaRange, includeAudio: Bool,
                    destination: SessionExportRecordDestination = .app) async throws -> LocalExportPackage {
        try await LocalExportService(store: store).export(sessionID: id.rawValue, range: range, includeAudio: includeAudio,
                                                          destination: destination)
    }

    /// T36 Save original, Export data and the records of copies saved outside JOVRA.
    func original(_ id: SessionID) async throws -> SessionOriginal {
        try await LocalExportService(store: store).original(sessionID: id.rawValue)
    }

    func writeSessionData(_ id: SessionID, into folder: URL) async throws -> SessionDataFiles {
        try await LocalExportService(store: store).writeSessionData(sessionID: id.rawValue, into: folder)
    }

    func recordSaved(_ kind: SessionExportRecordKind, for id: SessionID, destination: SessionExportRecordDestination,
                     eventLogVersion: Int, includesAudio: Bool, range: MediaRange? = nil) async throws {
        _ = try await LocalExportService(store: store).recordSaved(kind, sessionID: id.rawValue, destination: destination,
            eventLogVersion: eventLogVersion, includesAudio: includesAudio, range: range)
    }

    func saveRecording(sessionID: String, recording: SessionRecording, marks: [SessionMark]) async throws {
        try await store.saveCapture(recording, marks: marks, for: sessionID)
    }
}

private extension MediaLibrary {
    /// Reopening or restoring a document is not proof its video is still local.
    /// Only inspect finalized parts. A partial recovery can include rejected parts.
    func hasProcessingOriginals(_ document: SessionDocument) async -> Bool {
        for part in document.recording.segments where part.finalized {
            guard part.durationMs > 0, part.file.path.hasPrefix("originals/"),
                  let url = try? await fileURL(sessionID: document.id, relativePath: part.file.path),
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true, let size = values.fileSize, size > 0,
                  part.file.bytes == nil || part.file.bytes == size else { return false }
        }
        return true
    }
}
