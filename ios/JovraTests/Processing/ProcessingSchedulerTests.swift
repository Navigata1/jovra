import AVFoundation
import Foundation
import JovraCore
import JovraMedia
import XCTest
@testable import Jovra

/// T27: the scheduler adapter over a real library and queue file. The simulator never launches
/// background tasks and cannot set Low Power Mode or the thermal state, so the device state is injected
/// (`-processingDevice`), leaving the foreground is driven through `backgroundChanged`, and the overnight
/// request is counted instead of submitted.
@MainActor
final class ProcessingSchedulerTests: XCTestCase {
    private var root: URL!
    private var schedulers: [ProcessingScheduler] = []

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("JOVRA-scheduler-\(UUID().uuidString)")
    }

    /// Stops every scheduler a test opened (as if JOVRA left the foreground without continued
    /// processing) and lets its interrupt settle before the library folder is removed.
    override func tearDown() async throws {
        for scheduler in schedulers {
            scheduler.continuedProcessingRefused()
            scheduler.backgroundChanged(true)
        }
        try await waitUntil("every scheduler has stopped", timeout: .seconds(5)) {
            schedulers.allSatisfy { scheduler in
                ProcessingStage.allCases.allSatisfy { stage in
                    !scheduler.jobs.values.contains { $0[stage].status == .running }
                }
            }
        }
        schedulers = []
        try? FileManager.default.removeItem(at: root)
    }

    func testStartedMonitorIsReleasedWithItsOwner() {
        weak var retired: ProcessingConditionsMonitor?
        autoreleasepool {
            let monitor = ProcessingConditionsMonitor(launch: LaunchConfiguration())
            retired = monitor
            monitor.start()
            monitor.start()
        }
        XCTAssertNil(retired, "App-wide activity must not retain a retired processing monitor")
    }

    // MARK: No analyzer registered

    func testWithNoAnalyzerAQueuedAnalysisIsUnavailableUnderALowPowerModeHold() async throws {
        let (scheduler, session) = try await scheduled(device: .lowPowerOnBattery, analyzer: nil)
        let analyze = try XCTUnwrap(scheduler.job(session)?.analyze)
        XCTAssertEqual(analyze.status, .unavailable, "not left queued behind the Low Power Mode hold")
        XCTAssertEqual(analyze.reason, .noAnalyzerRegistered)
        XCTAssertNil(ProcessingStagePresentation.analysisAction(for: analyze.status), "no Pause analysis")
        XCTAssertNil(ProcessingStagePresentation.backgroundNote(analysis: analyze.status,
                                                                continuesInBackground: scheduler.continuesInBackground))
        let row = ProcessingStagePresentation.rows(original: nil, recordingMode: .simulatorFixture, job: scheduler.job(session),
                                                   hold: scheduler.hold, locale: Locale(identifier: "en_US"))[2]
        XCTAssertEqual(row.status, "Unavailable")
        let stored = try await library().load(session)
        XCTAssertEqual(stored.analysis?.state, .unavailable, "the analysis facet agrees")
    }

    // These tests require a controllable thermal hold or a running fixture analyzer.
    #if DEBUG
    func testWithNoAnalyzerAQueuedAnalysisIsUnavailableWhileTheIPhoneIsTooWarm() async throws {
        let (scheduler, session) = try await scheduled(device: .tooWarm, analyzer: nil)
        try await waitUntil("the heat hold is reported") { scheduler.hold == .tooWarm }
        XCTAssertEqual(scheduler.job(session)?.analyze.status, .unavailable)
        XCTAssertEqual(scheduler.job(session)?.prepareReplay.status, .queued, "prepare replay still waits for the iPhone to cool")
        let row = ProcessingStagePresentation.rows(original: nil, recordingMode: .simulatorFixture, job: scheduler.job(session),
                                                   hold: scheduler.hold, locale: Locale(identifier: "en_US"))[2]
        XCTAssertEqual(row.status, "Unavailable")
        XCTAssertFalse(row.detail.contains("cool down"))
    }

    func testAnInterruptionDuringPlayerPausePreservesThePauseAndCheckpoint() async throws {
        let (scheduler, session) = try await scheduled(device: nil, analyzer: .steady)
        try await waitUntil("analysis has work to preserve") {
            (scheduler.job(session)?.analyze.progress ?? 0) > 0
        }
        let progress = try XCTUnwrap(scheduler.job(session)?.analyze.progress)
        // The main actor handles expiry at the first suspension of the pause action.
        let expiry = Task { @MainActor in scheduler.interruptRunning() }
        await scheduler.pauseAnalysis(session)
        await expiry.value
        let stored = try await library().processing().job(session.rawValue)
        XCTAssertEqual(stored?.analyze.status, .paused)
        XCTAssertGreaterThanOrEqual(stored?.analyze.progress ?? 0, progress)
        XCTAssertEqual(scheduler.job(session)?.analyze.status, .paused)
        let reopened = try LocalCaptureLibrary(root: root)
        let restored = try await reopened.processing().job(session.rawValue)
        XCTAssertEqual(restored?.analyze, stored?.analyze)
        XCTAssertEqual(restored?.analyze.status, .paused)
    }

    func testLeavingWhileStartIsBeingSavedPreventsTheAnalyzerFromStarting() async throws {
        try await leaveDuringStart(failMirror: false)
    }

    func testOvernightRequestSurvivesAFailedInterruptionMirror() async throws {
        try await leaveDuringStart(failMirror: true)
    }

    private func leaveDuringStart(failMirror: Bool) async throws {
        let started = DispatchSemaphore(value: 0)
        let injected = DispatchSemaphore(value: 0)
        // Suspend the real session write after rename, before the scheduler can see it return.
        let (writes, signal) = AsyncStream<Void>.makeStream()
        let resumeWrite = DispatchSemaphore(value: 0)
        let library = try LocalCaptureLibrary(root: root, writeFault: { checkpoint in
            guard case .documentRenamed(let url) = checkpoint, url.lastPathComponent == "session.json" else { return }
            let state = try ContractCodec.decode(SessionDocument.self, from: Data(contentsOf: url)).analysis?.state
            if failMirror, state == .queued, started.wait(timeout: .now()) == .success {
                injected.signal()
                throw CocoaError(.fileWriteUnknown)
            }
            guard state == .running else { return }
            started.signal()
            signal.yield()
            if resumeWrite.wait(timeout: .now() + 5) != .success { throw CocoaError(.fileWriteUnknown) }
        })
        var launch = LaunchConfiguration()
        launch.processingAnalyzer = .steady
        let scheduler = ProcessingScheduler(launch: launch, library: .ready(library))
        schedulers.append(scheduler)
        scheduler.continuedProcessingRefused()
        let overnight = Counter()
        scheduler.submitOvernightRequest = { overnight.count += 1 }
        await scheduler.activate()
        let session = try await savedFixture(in: library)
        let interruption = Task { @MainActor in
            for await _ in writes {
                scheduler.backgroundChanged(true)
                resumeWrite.signal()
                return
            }
        }
        defer { signal.finish(); interruption.cancel(); resumeWrite.signal() }
        await scheduler.enqueue(session)
        try await waitUntil("the pending start is returned to the overnight queue") {
            overnight.count == 1 || (scheduler.job(session)?.analyze.progress ?? 0) > 0
        }
        let stored = try await library.processing().job(session.rawValue)
        XCTAssertEqual(overnight.count, 1)
        XCTAssertEqual(stored?.analyze.status, .queued)
        XCTAssertEqual(stored?.analyze.progress, 0)
        XCTAssertEqual(scheduler.job(session)?.analyze.status, .queued)
        if failMirror { XCTAssertEqual(injected.wait(timeout: .now()), .success) }
    }

    func testFixtureCaptureSuspendsAnalysisAndStopResumesFromItsCheckpoint() async throws {
        let library = try library()
        let id = try await library.createCapture(Self.seed, mode: .simulatorFixture)
        let folder = try await library.recordingFolder(id)
        let source = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let clock = VirtualCaptureClock()
        let camera = FixtureCamera(url: source, duration: CMTime(value: 1, timescale: 1), clock: clock)
        let budget = FakeDeviceBudget(.init(freeBytes: 64 * 1024 * 1024, batteryFraction: nil,
                                            lowPowerMode: false, thermalState: .nominal))
        let engine = CaptureEngine(source: camera, clock: clock, sink: library, budget: budget, activity: .app)
        _ = try await engine.prepare(.init(width: 1280, height: 720), microphone: .denied)
        let (scheduler, session) = try await scheduled(device: nil, analyzer: .steady)
        try await waitUntil("analysis has started") { (scheduler.job(session)?.analyze.progress ?? 0) > 0 }
        let before = try XCTUnwrap(scheduler.job(session)?.analyze.progress)
        let checkpoint: Double
        do {
            try await engine.start(sessionID: id.rawValue, folder: folder)
            XCTAssertTrue(scheduler.conditions.captureActive)
            try await waitUntil("capture holds the interrupted stage") {
                scheduler.hold == .captureActive && scheduler.job(session)?.analyze.status == .queued
            }
            checkpoint = try XCTUnwrap(scheduler.job(session)?.analyze.progress)
            XCTAssertGreaterThanOrEqual(checkpoint, before)
            try await camera.waitUntilFinished()
            let held = try await library.processing().job(session.rawValue)
            XCTAssertEqual(held?.analyze.progress, checkpoint)
        } catch {
            _ = try? await engine.stop()
            throw error
        }
        let recording = try await engine.stop()
        XCTAssertTrue(recording.mediaAvailable)
        try await waitUntil("capture release resumes analysis") {
            (scheduler.job(session)?.analyze.progress ?? 0) > checkpoint
        }
    }

    func testAnAcknowledgedQueueStartStillRunsAfterTheSessionMirrorThrows() async throws {
        let library = try LocalCaptureLibrary(root: root, writeFault: { checkpoint in
            guard case .documentRenamed(let url) = checkpoint, url.lastPathComponent == "session.json" else { return }
            let session = try ContractCodec.decode(SessionDocument.self, from: Data(contentsOf: url))
            if session.analysis?.state == .running { throw CocoaError(.fileWriteUnknown) }
        })
        var launch = LaunchConfiguration()
        launch.processingAnalyzer = .steady
        let scheduler = ProcessingScheduler(launch: launch, library: .ready(library))
        schedulers.append(scheduler)
        let id = try await savedFixture(in: library)
        await scheduler.activate()
        await scheduler.enqueue(id)
        try await waitUntil("the committed analysis job has a worker") {
            (scheduler.job(id)?.analyze.progress ?? 0) > 0
        }
        let stored = try await library.processing().job(id.rawValue)
        XCTAssertGreaterThan(stored?.analyze.progress ?? 0, 0)
        await scheduler.pauseAnalysis(id)
        let paused = try await library.load(id)
        XCTAssertEqual(paused.analysis?.state, .paused)
    }

    func testCaptureEndingDuringQueueSelectionDoesNotLeaveAStaleHold() async throws {
        let (scheduler, session) = try await scheduled(device: nil, analyzer: .steady, background: true)
        // A short capture overlaps the decision. The monitor receives both edges
        // when the camera is already idle, so it has no condition change to send.
        var capturing = true
        scheduler.captureActive = {
            defer { capturing = false }
            return capturing
        }
        scheduler.backgroundChanged(false)
        try await waitUntil("the decision has returned") {
            scheduler.hold == .captureActive || (scheduler.job(session)?.analyze.progress ?? 0) > 0
        }
        XCTAssertGreaterThan(scheduler.job(session)?.analyze.progress ?? 0, 0)
    }

    func testPauseReportsFailedQueueWriteAndCanBeRetried() async throws {
        let (scheduler, session) = try await scheduled(device: nil, analyzer: .steady, background: true)
        let file = root.appendingPathComponent(ProcessingQueueStore.fileName)
        let held = root.appendingPathComponent("held.json")
        let manager = FileManager.default
        try manager.moveItem(at: file, to: held)
        try manager.createDirectory(at: file, withIntermediateDirectories: false)
        let failed = await scheduler.pauseAnalysis(session)
        XCTAssertFalse(failed)
        XCTAssertEqual(scheduler.job(session)?.analyze.status, .queued)
        try manager.removeItem(at: file)
        try manager.moveItem(at: held, to: file)
        let saved = await scheduler.pauseAnalysis(session)
        XCTAssertTrue(saved)
        XCTAssertEqual(scheduler.job(session)?.analyze.status, .paused)
    }

    func testTrashStopsActiveWorkKeepsAPlayerPauseAndRestoreWakesOnlyEligibleSessions() async throws {
        let library = try library()
        let source = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let id = try await library.importFile(source, playerName: "P")
        var launch = LaunchConfiguration()
        launch.processingAnalyzer = .steady
        let scheduler = ProcessingScheduler(launch: launch, library: .ready(library))
        schedulers.append(scheduler)
        await scheduler.enqueue(id)
        try await waitUntil("analysis has a checkpoint") { (scheduler.job(id)?.analyze.progress ?? 0) > 0 }
        let progress = try XCTUnwrap(scheduler.job(id)?.analyze.progress)
        try await library.trash(id)
        XCTAssertNil(scheduler.job(id))
        await scheduler.enqueue(id)
        XCTAssertNil(scheduler.job(id), "a late save must not restart a trashed session")
        let other = try await savedFixture(in: library)
        await scheduler.enqueue(other)
        try await waitUntil("the next session can run") { (scheduler.job(other)?.analyze.progress ?? 0) > 0 }
        await scheduler.pauseAnalysis(other)
        scheduler.backgroundChanged(true)
        try await library.restore(id)
        let restored = try XCTUnwrap(scheduler.job(id)?.analyze)
        XCTAssertEqual(restored.status, .queued)
        XCTAssertGreaterThanOrEqual(restored.progress, progress)
        scheduler.backgroundChanged(false)
        try await waitUntil("restored work resumes") { (scheduler.job(id)?.analyze.progress ?? 0) > restored.progress }
        await scheduler.pauseAnalysis(id)
        let paused = try XCTUnwrap(scheduler.job(id)?.analyze)
        try await library.trash(id)
        try await library.restore(id)
        XCTAssertEqual(scheduler.job(id)?.analyze, paused)
        XCTAssertEqual(paused.status, .paused)
        try await library.trash(id)
        try await library.purge(id)
        await scheduler.enqueue(id)
        XCTAssertNil(scheduler.job(id))
        let persisted = try JSONDecoder().decode(ProcessingQueue.self,
            from: Data(contentsOf: root.appendingPathComponent(ProcessingQueueStore.fileName)))
        XCTAssertNil(persisted.job(id.rawValue))
        XCTAssertEqual(persisted.job(other.rawValue)?.analyze.status, .paused)
    }

    func testRestoringWithoutTheOriginalKeepsWorkDormantUntilTheFileReturns() async throws {
        let library = try library()
        let source = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let id = try await library.importFile(source, playerName: "P")
        let queue = try await library.processing()
        try await queue.enqueue(id.rawValue, originalSaved: true)
        try await queue.pauseAnalysis(for: id.rawValue)
        let document = try await library.load(id)
        let path = try XCTUnwrap(document.recording.segments.first?.file.path)
        let original = try await library.fileURL(id, relativePath: path)
        let held = root.appendingPathComponent("temporarily-offline.mp4")
        try await library.trash(id)
        try FileManager.default.moveItem(at: original, to: held)
        try await library.restore(id)
        try await queue.enqueue(id.rawValue, originalSaved: true)
        let unavailable = await queue.job(id.rawValue)
        XCTAssertNil(unavailable)
        let reopened = try LocalCaptureLibrary(root: root)
        let missing = try await reopened.processing().job(id.rawValue)
        XCTAssertNil(missing)
        try FileManager.default.moveItem(at: held, to: original)
        try await queue.enqueue(id.rawValue, originalSaved: true)
        let inProcess = await queue.job(id.rawValue)
        XCTAssertEqual(inProcess?.analyze.status, .paused)
        let available = try LocalCaptureLibrary(root: root)
        let restored = try await available.processing().job(id.rawValue)
        XCTAssertEqual(restored?.analyze.status, .paused)
    }

    func testAnUnfinishedCaptureCanWaitForMediaButCannotClaimAnOriginal() async throws {
        let library = try library()
        let id = try await library.createCapture(Self.seed, mode: .simulatorFixture)
        let queue = try await library.processing()
        try await queue.enqueue(id.rawValue, originalSaved: true)
        let rejected = await queue.job(id.rawValue)
        XCTAssertNil(rejected)
        try await queue.enqueue(id.rawValue, originalSaved: false)
        try await queue.pauseAnalysis(for: id.rawValue)
        try await queue.enqueue(id.rawValue, originalSaved: true)
        let pending = await queue.job(id.rawValue)
        XCTAssertEqual(pending?.originalSaved, false)
        XCTAssertEqual(pending?.analyze.status, .paused)
    }

    // MARK: Leaving JOVRA without continued processing

    func testLeavingJOVRAStopsAnalysisDoesNotRestartItInTheBackgroundAndAsksForTheOvernightTask() async throws {
        let overnight = Counter()
        let (scheduler, session) = try await scheduled(device: nil, analyzer: .steady, background: false, overnight: overnight)
        scheduler.continuedProcessingRefused() // the iOS 18 path (and the refused path on iOS 26)
        try await waitUntil("analysis runs") {
            scheduler.job(session)?.analyze.status == .running && (scheduler.job(session)?.analyze.progress ?? 0) > 0
        }

        scheduler.backgroundChanged(true)
        try await waitUntil("the interrupt settles at the saved progress") { scheduler.job(session)?.analyze.status == .queued }
        let saved = try XCTUnwrap(scheduler.job(session)?.analyze.progress)
        XCTAssertEqual(overnight.count, 1, "the overnight task is asked for once the interrupted stage is queued again")

        // Several fixture-analyzer steps (250 ms each) later, nothing has restarted.
        try await Task.sleep(for: .milliseconds(1500))
        let stored = try await library().processing().job(session.rawValue)
        XCTAssertEqual(stored?.analyze.status, .queued, "the queue file shows no restart in the background")
        XCTAssertEqual(stored?.analyze.progress, saved, "and no progress made in the background")
        XCTAssertEqual(overnight.count, 1, "asked for once per stay in the background")

        scheduler.backgroundChanged(false)
        try await waitUntil("analysis continues in the foreground from where it stopped") {
            (scheduler.job(session)?.analyze.progress ?? 0) > saved
        }
        XCTAssertEqual(overnight.count, 1, "no overnight request from the foreground")
    }

    func testANewStageDoesNotStartInTheBackgroundEvenWithContinuedProcessing() async throws {
        let overnight = Counter()
        let (scheduler, session) = try await scheduled(device: nil, analyzer: .steady, background: true, overnight: overnight)
        // Enqueued while JOVRA is already in the background (an import finishing, say).
        let library = try library()
        let other = try await savedFixture(in: library)
        await scheduler.enqueue(other)
        try await Task.sleep(for: .milliseconds(500))
        for id in [session, other] {
            XCTAssertNotEqual(scheduler.job(id)?.prepareReplay.status, .running)
            XCTAssertNotEqual(scheduler.job(id)?.analyze.status, .running)
        }
        XCTAssertEqual(overnight.count, 1, "work left in the background asks for the overnight task, once")

        scheduler.backgroundChanged(false)
        try await waitUntil("returning to JOVRA starts the queue") { scheduler.job(session)?.analyze.status == .running }
    }

    #else
    func testReleaseCannotAnalyzeAnOriginalWithAnInjectedFixture() async throws {
        var launch = LaunchConfiguration()
        launch.processingAnalyzer = .steady
        launch.processingDevice = .tooWarm
        let library = try library()
        let source = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        let id = try await library.importFile(source, playerName: "P")
        let scheduler = ProcessingScheduler(launch: launch, library: .ready(library))
        schedulers.append(scheduler)
        await scheduler.enqueue(id)
        let stage = try XCTUnwrap(scheduler.job(id)?.analyze)
        XCTAssertEqual(stage.status, .unavailable)
        XCTAssertEqual(stage.reason, .noAnalyzerRegistered)
        XCTAssertEqual(stage.progress, 0)
        let document = try await library.load(id)
        XCTAssertEqual(document.analysis?.state, .unavailable)
    }
    #endif

    // MARK: Helpers

    private static let seed = CaptureSessionSeed(title: "Scheduler fixture", players: [
        .init(id: "a", displayName: "Player A", handedness: .unknown, backhand: .unknown, isSelf: true),
        .init(id: "b", displayName: "Player B", handedness: .unknown, backhand: .unknown, isSelf: false),
    ], format: .init(presetId: .bestOf1, setsToWin: .value1, gameScoring: .ad,
                     set: .tiebreakSet(.init(games: 6, tiebreakAt: 6, tiebreak: .init(points: 7))), lets: .let),
        toss: .init(firstServer: "a", startingEnds: .init(A: .near, B: .far)))

    /// Counts overnight requests instead of submitting them.
    final class Counter { var count = 0 }

    private var openedLibrary: LocalCaptureLibrary?

    private func library() throws -> LocalCaptureLibrary {
        if let openedLibrary { return openedLibrary }
        let library = try LocalCaptureLibrary(root: root)
        openedLibrary = library
        return library
    }

    private func savedFixture(in library: LocalCaptureLibrary) async throws -> SessionID {
        let source = try XCTUnwrap(Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4"))
        do { return try await library.importFile(source, playerName: "P") }
        catch FilesImportError.duplicate(let candidate) {
            return try await library.importFile(source, playerName: "P", importingAgain: candidate.fingerprint)
        }
    }

    /// A scheduler over a fresh library with one playable session queued.
    private func scheduled(device: LaunchConfiguration.ProcessingDevice?, analyzer: LaunchConfiguration.ProcessingAnalyzer?,
                           background: Bool = false, overnight: Counter = Counter()) async throws -> (ProcessingScheduler, SessionID) {
        var launch = LaunchConfiguration()
        launch.processingDevice = device
        launch.processingAnalyzer = analyzer
        let library = try library()
        let scheduler = ProcessingScheduler(launch: launch, library: .ready(library))
        schedulers.append(scheduler)
        scheduler.submitOvernightRequest = { overnight.count += 1 }
        await scheduler.activate()
        scheduler.backgroundChanged(background)
        let session = try await savedFixture(in: library)
        await scheduler.enqueue(session)
        return (scheduler, session)
    }

    private func waitUntil(_ what: String, timeout: Duration = .seconds(10), _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            guard ContinuousClock.now < deadline else { return XCTFail("timed out waiting until \(what)") }
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}
