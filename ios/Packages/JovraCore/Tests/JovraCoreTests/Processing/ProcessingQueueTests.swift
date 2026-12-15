import Foundation
import XCTest
@testable import JovraCore

/// T27: the processing queue's state machine (pure) and its persistence (ProcessingQueueStore).
final class ProcessingQueueTests: XCTestCase {
    private let idle = ProcessingConditions(captureActive: false, thermal: .nominal, externalPower: true,
                                            lowPowerMode: false, backup: .awaitingSetup)

    // MARK: Stages are independent

    func testAFailedAnalyzeLeavesPrepareReplayAndBackupToRunOnTheirOwn() throws {
        var queue = ProcessingQueue()
        queue.enqueue("s1", originalSaved: true)
        try queue.start(.analyze, for: "s1", under: idle)
        try queue.fail(.analyze, for: "s1", reason: .analyzerFailed)

        XCTAssertEqual(queue.job("s1")?.analyze.status, .failed)
        XCTAssertEqual(queue.job("s1")?.prepareReplay.status, .queued, "a failed analyze does not touch prepare replay")
        XCTAssertEqual(queue.next(under: idle), .run(.prepareReplay, "s1"), "prepare replay still runs after analysis failed")

        try queue.start(.prepareReplay, for: "s1", under: idle)
        try queue.complete(.prepareReplay, for: "s1")
        XCTAssertEqual(queue.job("s1")?.prepareReplay.status, .done)
        XCTAssertEqual(queue.job("s1")?.analyze.status, .failed, "completing one stage does not clear another's failure")
    }

    func testAnalyzeDoesNotWaitForPrepareReplay() throws {
        var queue = ProcessingQueue()
        queue.enqueue("s1", originalSaved: true)
        try queue.start(.prepareReplay, for: "s1", under: idle)
        try queue.fail(.prepareReplay, for: "s1", reason: .mediaUnreadable)
        XCTAssertEqual(queue.next(under: idle), .run(.analyze, "s1"))
    }

    func testNothingRunsBeforeTheOriginalIsSaved() throws {
        var queue = ProcessingQueue()
        queue.enqueue("s1", originalSaved: false)
        XCTAssertEqual(queue.next(under: idle), .idle)
        XCTAssertThrowsError(try queue.start(.prepareReplay, for: "s1", under: idle)) {
            XCTAssertEqual($0 as? ProcessingQueueError, .originalNotSaved)
        }
        queue.enqueue("s1", originalSaved: true)
        XCTAssertEqual(queue.next(under: idle), .run(.prepareReplay, "s1"), "enqueue again records the saved original")
    }

    // MARK: Capture activity, heat and power

    func testNoStageStartsWhileCaptureActivityIsTrue() throws {
        var queue = ProcessingQueue()
        queue.enqueue("s1", originalSaved: true)
        var recording = idle
        recording.captureActive = true
        XCTAssertEqual(queue.next(under: recording), .hold(.captureActive))
        for stage in ProcessingStage.allCases {
            XCTAssertThrowsError(try queue.start(stage, for: "s1", under: recording)) {
                XCTAssertEqual($0 as? ProcessingQueueError, .held(.captureActive))
            }
            XCTAssertEqual(queue.job("s1")?[stage].status, stage == .backup ? .blocked : .queued)
        }
    }

    func testStagesWaitForFairThermalStateOrBetter() throws {
        var queue = ProcessingQueue()
        queue.enqueue("s1", originalSaved: true)
        var conditions = idle
        conditions.thermal = .fair
        XCTAssertEqual(queue.next(under: conditions), .run(.prepareReplay, "s1"), "fair is allowed")
        conditions.thermal = .serious
        XCTAssertEqual(queue.next(under: conditions), .hold(.tooWarm))
        conditions.thermal = .critical
        XCTAssertEqual(queue.next(under: conditions), .hold(.tooWarm))
    }

    func testAnalysisPrefersPowerAndWaitsWhenLowPowerModeIsOnWithoutCharging() throws {
        var queue = ProcessingQueue()
        queue.enqueue("s1", originalSaved: true)
        try queue.start(.prepareReplay, for: "s1", under: idle)
        try queue.complete(.prepareReplay, for: "s1")
        var battery = idle
        battery.externalPower = false
        XCTAssertEqual(queue.next(under: battery), .run(.analyze, "s1"), "battery alone does not stop analysis")
        battery.lowPowerMode = true
        XCTAssertEqual(queue.next(under: battery), .hold(.lowPower))
        battery.externalPower = true
        XCTAssertEqual(queue.next(under: battery), .run(.analyze, "s1"), "charging lifts the Low Power Mode wait")
    }

    func testSessionsRunInTheOrderTheyWereSaved() throws {
        var queue = ProcessingQueue()
        queue.enqueue("older", originalSaved: true)
        queue.enqueue("newer", originalSaved: true)
        XCTAssertEqual(queue.next(under: idle), .run(.prepareReplay, "older"), "sessions run in the order they were saved")
    }

    func testInterruptingAnalysisDoesNotRequeueAnIndependentBackup() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessions = try SessionStore(root: root)
        let document = try Self.sampleDocument()
        try await sessions.create(document)
        let store = try ProcessingQueueStore(root: root, sessions: sessions)
        try await store.enqueue(document.id, originalSaved: true)
        var ready = idle
        ready.backup = .ready
        try await store.updateBackup(.ready)
        try await store.start(.backup, for: document.id, under: ready)
        try await store.report(.backup, for: document.id, progress: 0.25)
        try await store.start(.analyze, for: document.id, under: ready)
        try await store.report(.analyze, for: document.id, progress: 0.75)
        try await store.interrupt(.analyze, for: document.id)
        let job = await store.job(document.id)
        XCTAssertEqual(job?.analyze.status, .queued)
        XCTAssertEqual(job?.analyze.progress, 0.75)
        XCTAssertEqual(job?.backup.status, .running)
        XCTAssertEqual(job?.backup.progress, 0.25)
        try await store.complete(.backup, for: document.id)
    }

    // MARK: Pause, resume, retry, unavailable

    func testPauseHoldsAnalysisAtItsProgressAndResumeContinuesFromThere() throws {
        var queue = ProcessingQueue()
        queue.enqueue("s1", originalSaved: true)
        try queue.start(.prepareReplay, for: "s1", under: idle)
        try queue.complete(.prepareReplay, for: "s1")
        try queue.start(.analyze, for: "s1", under: idle)
        try queue.report(.analyze, for: "s1", progress: 0.4)
        try queue.pauseAnalysis(for: "s1")

        XCTAssertEqual(queue.job("s1")?.analyze.status, .paused)
        XCTAssertEqual(queue.job("s1")?.analyze.progress, 0.4)
        XCTAssertEqual(queue.next(under: idle), .idle, "a paused analysis is never picked up")

        try queue.resumeAnalysis(for: "s1")
        XCTAssertEqual(queue.job("s1")?.analyze.status, .queued)
        XCTAssertEqual(queue.next(under: idle), .run(.analyze, "s1"))
        try queue.start(.analyze, for: "s1", under: idle)
        XCTAssertEqual(queue.job("s1")?.analyze.progress, 0.4, "resume continues from the saved progress")
    }

    func testProgressNeverMovesBackwardsOrPastTheEnd() throws {
        var queue = ProcessingQueue()
        queue.enqueue("s1", originalSaved: true)
        try queue.start(.analyze, for: "s1", under: idle)
        try queue.report(.analyze, for: "s1", progress: 0.6)
        try queue.report(.analyze, for: "s1", progress: 0.3)
        XCTAssertEqual(queue.job("s1")?.analyze.progress, 0.6)
        try queue.report(.analyze, for: "s1", progress: 1.7)
        XCTAssertEqual(queue.job("s1")?.analyze.progress, 1)
    }

    func testRetryRestartsAFailedAnalysisFromTheBeginning() throws {
        var queue = ProcessingQueue()
        queue.enqueue("s1", originalSaved: true)
        try queue.start(.analyze, for: "s1", under: idle)
        try queue.report(.analyze, for: "s1", progress: 0.4)
        try queue.fail(.analyze, for: "s1", reason: .analyzerFailed)
        XCTAssertThrowsError(try queue.resumeAnalysis(for: "s1"), "a failure is retried, not resumed")
        try queue.retry(.analyze, for: "s1")
        let analyze = try XCTUnwrap(queue.job("s1")?.analyze)
        XCTAssertEqual(analyze.status, .queued)
        XCTAssertEqual(analyze.progress, 0)
        XCTAssertNil(analyze.reason)
        XCTAssertEqual(analyze.attempts, 2)
    }

    func testWithNoAnalyzerRegisteredTheAnalyzeStageIsUnavailableWithItsReason() throws {
        var queue = ProcessingQueue()
        queue.enqueue("s1", originalSaved: true)
        try queue.markUnavailable(.analyze, for: "s1", reason: .noAnalyzerRegistered)
        XCTAssertEqual(queue.job("s1")?.analyze.status, .unavailable)
        XCTAssertEqual(queue.job("s1")?.analyze.reason, .noAnalyzerRegistered)
        XCTAssertEqual(queue.next(under: idle), .run(.prepareReplay, "s1"))
        XCTAssertThrowsError(try queue.pauseAnalysis(for: "s1"))
    }

    func testWithNoAnalyzerEveryQueuedAnalysisIsUnavailableWhateverHoldIsInForce() throws {
        var queue = ProcessingQueue()
        queue.enqueue("s1", originalSaved: true)
        queue.enqueue("s2", originalSaved: false)
        try queue.start(.analyze, for: "s1", under: idle)
        try queue.report(.analyze, for: "s1", progress: 0.3)
        try queue.pauseAnalysis(for: "s1")
        try queue.resumeAnalysis(for: "s1")
        queue.enqueue("s3", originalSaved: true)
        try queue.start(.analyze, for: "s3", under: idle)
        try queue.fail(.analyze, for: "s3", reason: .analyzerFailed)

        // Low Power Mode without a charger and a hot iPhone both hold analysis; neither may leave an
        // analysis that this build cannot run looking like it is only waiting.
        var lowPower = idle
        lowPower.externalPower = false
        lowPower.lowPowerMode = true
        XCTAssertEqual(queue.next(under: lowPower, stages: [.analyze]), .hold(.lowPower), "precondition: analysis is held")

        let changed = queue.markQueuedUnavailable(.analyze, reason: .noAnalyzerRegistered)
        XCTAssertEqual(Set(changed), ["s1", "s2"], "queued analyses change, whether or not the original is saved yet")
        for id in ["s1", "s2"] {
            XCTAssertEqual(queue.job(id)?.analyze.status, .unavailable, id)
            XCTAssertEqual(queue.job(id)?.analyze.reason, .noAnalyzerRegistered, id)
        }
        XCTAssertEqual(queue.job("s3")?.analyze.status, .failed, "a stage that is not queued is left alone")
        XCTAssertEqual(queue.job("s1")?.prepareReplay.status, .queued, "other stages are untouched")
        XCTAssertEqual(queue.next(under: lowPower, stages: [.analyze]), .idle, "nothing is left waiting on the hold")
        var warm = idle
        warm.thermal = .serious
        XCTAssertEqual(queue.next(under: warm), .hold(.tooWarm), "prepare replay still waits for the iPhone to cool down")
        XCTAssertTrue(queue.markQueuedUnavailable(.analyze, reason: .noAnalyzerRegistered).isEmpty, "idempotent")
    }

    func testTheStoreMarksQueuedAnalysesUnavailableAndMirrorsTheFacet() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessions = try SessionStore(root: root)
        let document = try Self.sampleDocument()
        try await sessions.create(document)
        let store = try ProcessingQueueStore(root: root, sessions: sessions)
        try await store.enqueue(document.id, originalSaved: true)

        try await store.markQueuedUnavailable(.analyze, reason: .noAnalyzerRegistered)

        let job = try await XCTUnwrapAsync(await store.job(document.id))
        XCTAssertEqual(job.analyze.status, .unavailable)
        let reopened = try ProcessingQueueStore(root: root, sessions: sessions)
        let persisted = await reopened.job(document.id)?.analyze.status
        XCTAssertEqual(persisted, .unavailable, "written to disk before it is acknowledged")
        let stored = try await sessions.load(document.id)
        XCTAssertEqual(stored.analysis?.state, .unavailable, "the analysis facet says unavailable too")
    }

    func testBackupWaitsForTheArchiveWithAReasonAndNeverRunsWithoutOne() throws {
        var queue = ProcessingQueue()
        queue.enqueue("s1", originalSaved: true)
        try queue.start(.prepareReplay, for: "s1", under: idle)
        try queue.complete(.prepareReplay, for: "s1")
        try queue.markUnavailable(.analyze, for: "s1", reason: .noAnalyzerRegistered)
        queue.updateBackup(.awaitingSetup)
        XCTAssertEqual(queue.job("s1")?.backup.status, .blocked)
        XCTAssertEqual(queue.job("s1")?.backup.reason, .awaitingArchiveSetup)
        queue.updateBackup(.waitingForWiFi)
        XCTAssertEqual(queue.job("s1")?.backup.reason, .waitingForWiFi)
        XCTAssertEqual(queue.next(under: idle), .idle, "a blocked backup is not runnable")
        queue.updateBackup(.ready)
        XCTAssertEqual(queue.job("s1")?.backup.status, .queued)
        XCTAssertNil(queue.job("s1")?.backup.reason)
        XCTAssertEqual(queue.next(under: idle), .run(.backup, "s1"))
        XCTAssertEqual(queue.next(under: idle, stages: [.prepareReplay, .analyze]), .idle,
                       "a scheduler that does not upload never picks the backup up")
    }

    // MARK: Facets

    func testAnalysisFacetFollowsTheAnalyzeStage() throws {
        var queue = ProcessingQueue()
        queue.enqueue("s1", originalSaved: true)
        XCTAssertEqual(queue.job("s1")?.analysisFacet.state, .queued)
        try queue.start(.analyze, for: "s1", under: idle)
        XCTAssertEqual(queue.job("s1")?.analysisFacet.state, .running)
        try queue.pauseAnalysis(for: "s1")
        XCTAssertEqual(queue.job("s1")?.analysisFacet.state, .paused)
        try queue.resumeAnalysis(for: "s1")
        try queue.start(.analyze, for: "s1", under: idle)
        try queue.fail(.analyze, for: "s1", reason: .analyzerFailed)
        XCTAssertEqual(queue.job("s1")?.analysisFacet, SessionAnalysis(state: .failed, reason: "analyzerFailed", runs: []))
        try queue.retry(.analyze, for: "s1")
        try queue.markUnavailable(.analyze, for: "s1", reason: .noAnalyzerRegistered)
        XCTAssertEqual(queue.job("s1")?.analysisFacet, SessionAnalysis(state: .unavailable, reason: "noAnalyzerRegistered", runs: []))
    }

    func testAFailedAnalyzeNeverChangesTheOriginalFacet() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessions = try SessionStore(root: root)
        var document = try Self.sampleDocument()
        document.original = .init(state: .saved, updatedAt: "2026-10-06T10:00:00Z")
        try await sessions.create(document)
        let originalBefore = try await sessions.load(document.id).original
        let processing = try ProcessingQueueStore(root: root, sessions: sessions)

        try await processing.enqueue(document.id, originalSaved: true)
        try await processing.start(.analyze, for: document.id, under: idle)
        try await processing.report(.analyze, for: document.id, progress: 0.5)
        try await processing.fail(.analyze, for: document.id, reason: .analyzerFailed)

        let after = try await sessions.load(document.id)
        XCTAssertEqual(after.original, originalBefore, "the original facet is untouched by a failed analysis")
        XCTAssertNotNil(after.original)
        XCTAssertEqual(after.analysis?.state, .failed, "only the analysis facet records the failure")
    }

    func testMirroringPreservesAnalyzerHistoryAndTheLatestExcludedSide() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessions = try SessionStore(root: root)
        var document = try Self.sampleDocument()
        let run = SessionAnalysisRunsItem(capabilityId: "audioHits", capabilityVersion: "1.0", status: .done)
        document.analysis = .init(state: .done, excludedSide: .left, runs: [run])
        try await sessions.create(document)
        let store = try ProcessingQueueStore(root: root, sessions: sessions)
        try await store.enqueue(document.id, originalSaved: true)
        let queued = try await sessions.load(document.id)
        XCTAssertEqual(queued.analysis, SessionAnalysis(state: .queued, excludedSide: .left, runs: [run]))

        try await store.start(.analyze, for: document.id, under: idle)
        let second = SessionAnalysisRunsItem(capabilityId: "audioHits", capabilityVersion: "2.0", status: .failed)
        try await sessions.update(document.id, facet: .analysis(.init(state: .running, excludedSide: .right, runs: [run, second])))
        try await store.fail(.analyze, for: document.id, reason: .analyzerFailed)
        let failed = try await sessions.load(document.id)
        XCTAssertEqual(failed.analysis, SessionAnalysis(state: .failed, reason: "analyzerFailed",
                                                       excludedSide: .right, runs: [run, second]))
        try await store.retry(.analyze, for: document.id)
        try await store.start(.analyze, for: document.id, under: idle)
        _ = try await ProcessingQueueStore.open(root: root, sessions: sessions)
        let relaunched = try await sessions.load(document.id)
        XCTAssertEqual(relaunched.analysis, SessionAnalysis(state: .queued, excludedSide: .right, runs: [run, second]))
    }

    func testReopeningASynchronizedQueueDoesNotRewriteTheSession() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessions = try SessionStore(root: root)
        let document = try Self.sampleDocument()
        try await sessions.create(document)
        let store = try ProcessingQueueStore(root: root, sessions: sessions)
        try await store.enqueue(document.id, originalSaved: true)
        let checking = try SessionStore(root: root) { _ in XCTFail("A synchronized session must not be rewritten") }
        let reopened = try await ProcessingQueueStore.open(root: root, sessions: checking)
        let job = await reopened.job(document.id)
        XCTAssertEqual(job?.analyze.status, .queued)
    }

    // MARK: Persistence across an app kill

    func testTrashAfterInterruptionKeepsTheCheckpointButCannotBeScheduledOrMirrored() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessions = try SessionStore(root: root)
        let id = try Self.sampleDocument().id
        try await sessions.create(Self.sampleDocument())
        let before = try await ProcessingQueueStore.open(root: root, sessions: sessions)
        try await before.enqueue(id, originalSaved: true)
        try await before.start(.analyze, for: id, under: idle)
        try await before.report(.analyze, for: id, progress: 0.45)
        try await sessions.trash(id)
        let held = try await sessions.load(id)
        let reopened = try await ProcessingQueueStore.open(root: root, sessions: sessions)
        let next = await reopened.next(under: idle)
        XCTAssertEqual(next, .idle)
        try await reopened.enqueue(id, originalSaved: true)
        try await reopened.markQueuedUnavailable(.analyze, reason: .noAnalyzerRegistered)
        let unchanged = try await sessions.load(id)
        XCTAssertEqual(unchanged.analysis, held.analysis)
        do {
            try await reopened.start(.prepareReplay, for: id, under: idle)
            XCTFail("A stale start must not claim a job in Trash")
        } catch ProcessingQueueError.unknownSession {}
        try await sessions.restoreFromTrash(id)
        let restored = try await ProcessingQueueStore.open(root: root, sessions: sessions)
        let job = await restored.job(id)
        XCTAssertEqual(job?.analyze.status, .queued)
        XCTAssertEqual(job?.analyze.progress, 0.45)
        let visible = await restored.next(under: idle)
        XCTAssertEqual(visible, .run(.prepareReplay, id))
    }

    func testPurgeRetriesRemovingThePersistedJobAfterAQueueWriteFails() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = FileManager.default
        defer { try? manager.removeItem(at: root) }
        let sessions = try SessionStore(root: root)
        let document = try Self.sampleDocument()
        let id = document.id
        try await sessions.create(document)
        let queue = try await ProcessingQueueStore.open(root: root, sessions: sessions)
        try await queue.enqueue(id, originalSaved: true)
        try await queue.beginLibraryChange(id)
        try await sessions.trash(id)
        let confirmation = try await sessions.purgeConfirmation(for: id)
        try await sessions.purge(id, confirmation: confirmation)
        let file = root.appendingPathComponent(ProcessingQueueStore.fileName)
        let held = root.appendingPathComponent("saved.json")
        try manager.moveItem(at: file, to: held)
        try manager.createDirectory(at: file, withIntermediateDirectories: false)
        await queue.endLibraryChange(id)
        let blocked = await queue.next(under: idle)
        XCTAssertEqual(blocked, .idle)
        try manager.removeItem(at: file)
        try manager.moveItem(at: held, to: file)
        await queue.synchronizeFacets()
        let persisted = try JSONDecoder().decode(ProcessingQueue.self, from: Data(contentsOf: file))
        XCTAssertNil(persisted.job(id))
    }

    func testStatePersistedBeforeAnAppKillResumesAfterRelaunch() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessions = try SessionStore(root: root)
        let document = try Self.sampleDocument()
        try await sessions.create(document)

        do {
            let before = try ProcessingQueueStore(root: root, sessions: sessions)
            try await before.enqueue(document.id, originalSaved: true)
            try await before.start(.prepareReplay, for: document.id, under: idle)
            try await before.complete(.prepareReplay, for: document.id)
            try await before.start(.analyze, for: document.id, under: idle)
            try await before.report(.analyze, for: document.id, progress: 0.35)
            // The process is killed here: no pause, no completion, nothing else is written.
        }

        let relaunched = try await ProcessingQueueStore.open(root: root, sessions: sessions)
        let job = try await XCTUnwrapAsync(await relaunched.job(document.id))
        XCTAssertEqual(job.prepareReplay.status, .done, "finished work stays finished")
        XCTAssertEqual(job.analyze.status, .queued, "interrupted work is queued again, not left running")
        XCTAssertEqual(job.analyze.progress, 0.35, "and resumes from its last saved progress")
        let next = await relaunched.next(under: idle)
        XCTAssertEqual(next, .run(.analyze, document.id))
        let stored = try await sessions.load(document.id)
        XCTAssertEqual(stored.analysis?.state, .queued, "the analysis facet no longer claims it is running")
    }

    func testAnUnreadableQueueFileStartsEmptyAndIsKeptAside() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessions = try SessionStore(root: root)
        try Data("{not json".utf8).write(to: root.appendingPathComponent(ProcessingQueueStore.fileName))
        let store = try ProcessingQueueStore(root: root, sessions: sessions)
        let jobs = await store.queue.jobs
        XCTAssertTrue(jobs.isEmpty)
        let aside = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("processing-queue.unreadable") }
        XCTAssertEqual(aside.count, 1, "the unreadable file is kept for diagnostics, not deleted")
    }

    private static func sampleDocument() throws -> SessionDocument {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<7 { url.deleteLastPathComponent() }
        var document = try ContractCodec.decode(SessionDocument.self, from: Data(contentsOf: url.appendingPathComponent("spec/fixtures/sample/jon-vs-alex.session.json")))
        document.original = .init(state: .saved)
        document.recording.mediaAvailable = true
        document.recording.segments = [
            SessionSegment(id: "first", index: 0, file: .init(path: "originals/first.mp4"), startMs: 0,
                           durationMs: 1_000, frameRate: .init(num: 30, den: 1), width: 1280, height: 720,
                           codec: .h264, hasAudio: false, finalized: true)
        ]
        return document
    }
}

private func XCTUnwrapAsync<T>(_ value: @autoclosure () async throws -> T?, file: StaticString = #filePath, line: UInt = #line) async throws -> T {
    let resolved = try await value()
    return try XCTUnwrap(resolved, file: file, line: line)
}
