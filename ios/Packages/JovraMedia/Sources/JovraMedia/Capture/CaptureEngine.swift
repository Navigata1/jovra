@preconcurrency import AVFoundation
import Foundation
import Darwin
import JovraCore

public enum CapturePhase: String, Sendable { case idle, ready, recording, pausing, paused, stopping, stopped }
public enum CapturePreviewMode: String, Sendable { case normal, dimmed, courtMode }
/// A segment that closed for a reason other than the player's own pause, still waiting for Resume or Stop.
public struct CaptureInterruption: Equatable, Sendable {
    public let startMs: Int
    public let reason: SessionGapReason
    /// The last checkpoint can belong to an earlier part, even at exactly the stop time.
    public fileprivate(set) var segmentFinalized: Bool
    public init(startMs: Int, reason: SessionGapReason, segmentFinalized: Bool = false) {
        self.startMs = startMs
        self.reason = reason
        self.segmentFinalized = segmentFinalized
    }
}
public struct CaptureStatus: Sendable {
    public let phase: CapturePhase
    public let recordingTime: MediaTime?
    public let savedThrough: MediaTime?
    public let sourceLabel: String
    public let budget: DeviceBudgetSnapshot?
    public let helpersMayRun: Bool
    public let previewMode: CapturePreviewMode
    /// Gaps the journal has recorded, in session time. A pending interruption is not yet one of them.
    public let gaps: [SessionGap]
    /// Set while paused by anything but the player (a call, the camera, heat); nil for a player's pause.
    public let interruption: CaptureInterruption?
}

/// Serial capture state; sample-buffer appends and transitions share one queue. Analysis, networking,
/// account and SessionStore are absent. The sole store handoff is the typed sink after stop/verification.
public final class CaptureEngine: @unchecked Sendable {
    /// One app-lifetime signal may be shared by every engine, so processing and upload workers subscribe once.
    public let activity: CaptureActivity
    private let source: any CaptureSource
    private let clock: any CaptureClock
    private let sink: any RecordingSink
    private let decodeSegment: @Sendable (URL) async throws -> DecodedCapture
    private let startWriting: @Sendable (AVAssetWriter) -> Bool
    private let budget: any DeviceBudget
    private var lastBudget: DeviceBudgetSnapshot?
    private let queue = DispatchQueue(label: "com.islanddevcrew.jovra.capture")
    private var phase = CapturePhase.idle
    private var preset: CapturePreset?
    private var format: CaptureSourceFormat?
    private var microphone = SessionRecordingMicrophone.notRequested
    private var journal: CaptureJournal?
    private var writer: CaptureSegmentWriter?
    private var segment: SessionSegment?
    private var attempt = UUID()
    private var sessionFolder: URL?
    private var sessionID: String?
    private var clockOrigin = CMTime.zero
    private var latestVideoTime = CMTime.zero
    private var pendingWithdrawal: SessionSegment?
    private var closedAwaitingVerification: (CaptureSegmentWriter, SessionSegment)?
    private var pendingGap: CaptureInterruption?
    /// Rebuilds the engine attempts on its own per recording before leaving the choice to the player.
    static let automaticRebuildLimit = 3
    private var automaticRebuilds = 0
    private var continuations: [UUID: AsyncStream<CaptureStatus>.Continuation] = [:]

    public convenience init(source: any CaptureSource, clock: any CaptureClock = RealtimeCaptureClock(), sink: any RecordingSink,
                budget: any DeviceBudget = LiveDeviceBudget(), activity: CaptureActivity = CaptureActivity()) {
        self.init(source: source, clock: clock, sink: sink, budget: budget, activity: activity,
                  decodeSegment: { try await decodeCaptureToEnd($0) })
    }
    init(source: any CaptureSource, clock: any CaptureClock, sink: any RecordingSink,
         budget: any DeviceBudget = LiveDeviceBudget(), activity: CaptureActivity = CaptureActivity(),
         startWriting: @escaping @Sendable (AVAssetWriter) -> Bool = { $0.startWriting() },
         decodeSegment: @escaping @Sendable (URL) async throws -> DecodedCapture) {
        self.startWriting = startWriting
        self.decodeSegment = decodeSegment
        self.source = source; self.clock = clock; self.sink = sink; self.budget = budget; self.activity = activity
    }
    public var status: CaptureStatus { queue.sync { makeStatus() } }
    public var recordedMarks: [SessionMark] { queue.sync { journal?.snapshot().marks ?? [] } }
    public var statuses: AsyncStream<CaptureStatus> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let id = UUID()
            queue.sync { continuations[id] = continuation; continuation.yield(makeStatus()) }
            continuation.onTermination = { [weak self] _ in self?.queue.async { [weak self] in self?.continuations.removeValue(forKey: id) } }
        }
    }
    @discardableResult public func prepare(_ preset: CapturePreset, microphone: SessionRecordingMicrophone) async throws -> PreflightReport {
        guard queue.sync(execute: { phase == .idle || phase == .stopped }) else { throw CaptureError.invalidState }
        guard preset.width > 0, preset.height > 0, preset.bitRate > 0, preset.bitRate <= 100_000_000,
              preset.frameRate.num > 0, preset.frameRate.num <= Int32.max, preset.frameRate.den > 0 else { throw CaptureError.unsupportedPreset }
        let format = try await source.prepare(preset: preset, microphone: microphone)
        let reading = try await budget.snapshot()
        queue.sync { self.preset = preset; self.format = format; self.microphone = microphone == .granted && !format.hasAudio ? .unavailable : microphone; self.lastBudget = reading; phase = .ready; emitStatus() }
        let estimate = Int64(preset.bitRate) * 3600 / 8
        var warnings: [CaptureWarning] = []
        if reading.freeBytes < 32 * 1024 * 1024 { warnings.append(.lowStorage) }
        if let battery = reading.batteryFraction, battery < 0.2 { warnings.append(.lowBattery) }
        if reading.lowPowerMode { warnings.append(.lowPowerMode) }
        if reading.thermalState == .serious || reading.thermalState == .critical { warnings.append(.phoneWarming) }
        return PreflightReport(format: format, supportedPresets: [preset], budget: reading,
                               estimatedStorageRange: estimate / 2 ... estimate + estimate / 5, warnings: warnings)
    }
    public func start(sessionID: String, folder: URL) async throws {
        // iOS can resolve an existing /var folder to /private/var while leaving a new
        // filename under the original alias. Build all journal/media paths from one root.
        let folder = folder.resolvingSymlinksInPath().standardizedFileURL
        let delivery = UUID()
        try queue.sync {
            guard phase == .ready else { throw CaptureError.invalidState }
            guard (lastBudget?.freeBytes ?? 0) >= 32 * 1024 * 1024 else { throw CaptureError.storageUnavailable }
            self.sessionID = sessionID; self.sessionFolder = folder; self.clockOrigin = clock.now(); latestVideoTime = .zero
            closedAwaitingVerification = nil; pendingWithdrawal = nil; pendingGap = nil
            automaticRebuilds = 0
            journal = try CaptureJournal(url: folder.appendingPathComponent("capture-journal.json"), sessionID: sessionID,
                                         mode: source.mode, microphone: microphone)
            try openSegment(at: .zero, attempt: delivery)
            phase = .recording; emitStatus()
        }
        activity.setActive(true)
        do { try await startSource(at: .zero, attempt: delivery) }
        catch { try? await interrupt(reason: .cameraError, from: delivery); throw error }
    }
    private func startSource(at time: CMTime, attempt: UUID) async throws {
        let delay = try queue.sync { () throws -> CMTime in
            guard phase == .recording, self.attempt == attempt else { throw CaptureError.invalidState }
            // Pass setup time through unrounded. Only the camera knows when the first exposure arrives.
            return max(.zero, CMTimeSubtract(CMTimeSubtract(clock.now(), clockOrigin), time))
        }
        try await source.start(at: time, setupDelay: delay, onSample: { [weak self] sample in
            guard let self else { throw CaptureError.invalidState }
            try self.queue.sync {
                guard self.phase == .recording, self.attempt == attempt else { return }
                if self.writer == nil {
                    guard sample.mediaType == .video else { return }
                    try self.beginWriting(firstPicture: CMSampleBufferGetPresentationTimeStamp(sample.buffer))
                }
                guard let writer = self.writer else { throw CaptureError.invalidState }
                try writer.append(sample)
                if sample.mediaType == .video {
                    self.latestVideoTime = writer.sessionVideoEnd
                    self.emitStatus()
                }
            }
        }, onFailure: { [weak self] error in
            let failure = error as? CaptureSourceFailure
            let reason: SessionGapReason = failure == .interrupted ? .interruption : .cameraError
            Task { [weak self] in
                guard let self else { return }
                do { try await self.interrupt(reason: reason, from: attempt) }
                catch CaptureError.invalidState { return }   // Not recording: nothing to close or rebuild.
                catch {}                                       // The segment close failed; the gap is still pending.
                if failure == .mediaServicesReset { await self.rebuildAfterReset(from: attempt) }
            }
        })
    }
    /// A media-services reset tears down the capture session but not the recording: rebuild the source and
    /// resume into a new segment, leaving a cameraError gap for the rebuild. If rebuilding fails, or the reset
    /// keeps recurring, the engine stays paused with that gap pending, so the player can resume or stop.
    private func rebuildAfterReset(from delivery: UUID) async {
        let request = queue.sync { () -> (CapturePreset, SessionRecordingMicrophone)? in
            guard phase == .paused, attempt == delivery, automaticRebuilds < Self.automaticRebuildLimit, let preset else { return nil }
            automaticRebuilds += 1
            return (preset, microphone)
        }
        guard let (preset, microphone) = request else { return }
        do {
            let rebuilt = try await source.prepare(preset: preset, microphone: microphone)
            guard queue.sync(execute: { () -> Bool in
                guard phase == .paused, attempt == delivery else { return false }
                format = rebuilt; return true
            }) else { return }
            try await resume()
        } catch {}
    }
    public func pause() async throws { try await interrupt(reason: .userPaused) }
    public func interrupt(reason: SessionGapReason) async throws {
        try await interrupt(reason: reason, from: nil)
    }
    private func interrupt(reason: SessionGapReason, from delivery: UUID?) async throws {
        let closing = try queue.sync { () throws -> (CaptureSegmentWriter?, SessionSegment) in
            guard phase == .recording, let segment, delivery == nil || delivery == attempt else { throw CaptureError.invalidState }
            phase = .pausing
            pendingGap = CaptureInterruption(
                startMs: Int(latestVideoTime.convertScale(1000, method: .roundHalfAwayFromZero).value), reason: reason)
            let closing = (writer, segment)
            self.writer = nil; self.segment = nil; emitStatus()
            return closing
        }
        await source.stop()
        do { try await closeSegment(closing.0, segment: closing.1) }
        catch {
            queue.sync {
                if closing.0 == nil { pendingWithdrawal = closing.1 }
                phase = .paused; emitStatus()
            }
            throw error
        }
        queue.sync {
            pendingGap?.segmentFinalized = closing.0 != nil
            phase = .paused; emitStatus()
        }
    }
    /// Queue only. An interruption can predate both the first frame and a writable journal.
    /// Until the exact empty intent is withdrawn, stay paused and retain the original gap.
    private func retryEmptyWithdrawal() throws {
        guard let pendingWithdrawal else { return }
        guard let journal else { throw CaptureError.invalidState }
        try journal.resolveEmptySegment(pendingWithdrawal, firstPictureMs: nil)
        self.pendingWithdrawal = nil
    }

    public func resume() async throws {
        // The system can suspend video decoding as the camera moves to the background.
        // The finished writer retains its file descriptor so the foreground checks the same file.
        let closed = try queue.sync {
            guard phase == .paused else { throw CaptureError.invalidState }
            try retryEmptyWithdrawal()
            phase = .pausing
            return closedAwaitingVerification
        }
        let time: CMTime
        let delivery = UUID()
        do {
            if let closed { try await verifyClosedSegment(closed.0, segment: closed.1) }
            time = try queue.sync {
                guard let gap = pendingGap else { throw CaptureError.invalidState }
                let now = CMTimeSubtract(clock.now(), clockOrigin)
                let start = max(gap.startMs, confirmedMilliseconds())
                let end = max(start, Int(now.convertScale(1000, method: .roundHalfAwayFromZero).value))
                let time = CMTime(value: Int64(end), timescale: 1000)
                try openSegment(at: time, attempt: delivery, after: SessionGap(startMs: start, endMs: end, reason: gap.reason))
                pendingGap = nil; latestVideoTime = time; phase = .recording; emitStatus()
                return time
            }
        } catch {
            queue.sync { phase = .paused; emitStatus() }
            throw error
        }
        do { try await startSource(at: time, attempt: delivery) }
        catch { try? await interrupt(reason: .cameraError, from: delivery); throw error }
    }
    @discardableResult public func stop() async throws -> SessionRecording {
        let closing = try queue.sync { () throws -> (CaptureSegmentWriter?, SessionSegment?) in
            guard phase == .recording || phase == .paused else { throw CaptureError.invalidState }
            try retryEmptyWithdrawal()
            phase = .stopping
            let result = (writer, segment); writer = nil; segment = nil; return result
        }
        await source.stop()
        do {
            if let segment = closing.1 {
                try await closeSegment(closing.0, segment: segment)
                if closing.0 == nil { queue.sync { pendingGap = CaptureInterruption(startMs: segment.startMs, reason: .other) } }
            } else if let closed = queue.sync(execute: { closedAwaitingVerification }) {
                // Stop retains the partial recording when foreground verification still fails.
                try? await verifyClosedSegment(closed.0, segment: closed.1)
            }
            let record = try queue.sync { () throws -> SessionRecording in
                guard let journal else { throw CaptureError.invalidState }
                if let gap = pendingGap {
                    let now = Int(CMTimeSubtract(clock.now(), clockOrigin).convertScale(1000, method: .roundHalfAwayFromZero).value)
                    let start = max(gap.startMs, confirmedMilliseconds())
                    try journal.appendGap(SessionGap(startMs: start, endMs: max(start, now), reason: gap.reason))
                    pendingGap = nil
                }
                guard !journal.snapshot().segments.isEmpty else { throw CaptureError.noVideo }
                try journal.finish(); phase = .stopped; emitStatus()
                return journal.snapshot().recording
            }
            activity.setActive(false)
            let handoff = queue.sync { (sessionID!, journal!.snapshot().marks ?? []) }
            try await sink.saveRecording(sessionID: handoff.0, recording: record, marks: handoff.1)
            return record
        } catch { queue.sync { phase = .stopped; emitStatus() }; activity.setActive(false); throw error }
    }
    /// Crash hook for fixture tests (internal; reached through @testable): the engine stops as a killed process would. The open segment is
    /// neither closed nor finalized, the journal is not finished and the sink is never called; what remains on
    /// disk is exactly what T16's RecoveryScanner must reconcile at the next launch.
    func simulateProcessDeath() async {
        let abandoned = queue.sync { () -> CaptureSegmentWriter? in
            let open = writer; writer = nil; segment = nil; pendingGap = nil; phase = .stopped; return open
        }
        await source.stop()
        abandoned?.abandon()
        activity.setActive(false)
    }
    @discardableResult public func refreshBudget() async throws -> SessionRecording? {
        let reading = try await budget.snapshot()
        let reaction = try queue.sync { () throws -> (stop: Bool, downgrade: Bool) in
            let previous = lastBudget
            lastBudget = reading
            guard phase == .recording || phase == .paused, let journal else { emitStatus(); return (false, false) }
            let tMs = Int(latestVideoTime.convertScale(1000, method: .roundHalfAwayFromZero).value)
            if previous?.thermalState != reading.thermalState {
                try journal.appendEvent(SessionCaptureEvent(tMs: tMs, kind: .thermalState, thermalState: reading.thermalState))
                if reading.thermalState == .serious { try journal.appendEvent(SessionCaptureEvent(tMs: tMs, kind: .courtModeOn)) }
                else if reading.thermalState == .nominal, previous?.thermalState == .serious || previous?.thermalState == .critical {
                    try journal.appendEvent(SessionCaptureEvent(tMs: tMs, kind: .courtModeOff))
                }
            }
            let lowSpace = reading.freeBytes < 32 * 1024 * 1024
            let lowBattery = reading.batteryFraction.map { $0 <= 0.02 } ?? false
            if lowSpace { try journal.appendEvent(SessionCaptureEvent(tMs: tMs, kind: .lowStorageStop)) }
            if lowBattery { try journal.appendEvent(SessionCaptureEvent(tMs: tMs, kind: .lowBatteryStop)) }
            emitStatus()
            let downgrade = reading.thermalState == .critical && phase == .recording &&
                (format.map { $0.frameRate.num > 30 * $0.frameRate.den } ?? false)
            return (reading.thermalState == .shutdown || lowSpace || lowBattery, downgrade)
        }
        if reaction.stop { return try await stop() }
        if reaction.downgrade {
            try await interrupt(reason: .thermal)
            var reduced = queue.sync { preset! }; reduced.frameRate = RecordedFrameRate(num: 30, den: 1)
            let newFormat = try await source.prepare(preset: reduced, microphone: queue.sync { microphone })
            try queue.sync {
                preset = reduced; format = newFormat
                try journal?.appendEvent(SessionCaptureEvent(tMs: Int(latestVideoTime.convertScale(1000, method: .roundHalfAwayFromZero).value),
                                                           kind: .frameRateChange, frameRate: newFormat.frameRate))
            }
            try await resume()
        }
        return nil
    }
    public func markPoint(note: String? = nil) throws -> MediaTime {
        try queue.sync {
            guard phase == .recording else { throw CaptureError.invalidState }
            let position = writer == nil ? max(latestVideoTime, CMTimeSubtract(clock.now(), clockOrigin)) : latestVideoTime
            let time = try MediaTime(value: position.value, timescale: position.timescale)
            try journal?.appendMark(SessionMark(id: UUID().uuidString.lowercased(),
                tMs: Int(position.convertScale(1000, method: .roundHalfAwayFromZero).value), kind: .point, note: note,
                provenance: RecordProvenance(status: .manual, source: "user", sample: source.mode == .simulatorFixture)))
            return time
        }
    }
    private func confirmedMilliseconds() -> Int {
        guard let last = journal?.snapshot().segments.last else { return 0 }
        return last.startMs + last.durationMs
    }
    private func openSegment(at time: CMTime, attempt: UUID, after gap: SessionGap? = nil) throws {
        guard let journal, let format else { throw CaptureError.invalidState }
        let index = journal.snapshot().segments.count
        var path = "originals/segment-\(index).mp4"
        // An empty attempt can leave bytes behind before AVAssetWriter reports failure.
        // Preserve them. Journal a fresh path before accepting samples on Resume.
        var existing = stat()
        if gap != nil, let folder = sessionFolder,
           lstat(folder.appendingPathComponent(path).path, &existing) == 0 {
            path = "originals/segment-\(index)-\(attempt.uuidString.lowercased()).mp4"
        }
        let segment = SessionSegment(id: "segment-\(index)", index: index,
            file: RecordFileReference(path: path, mimeType: "video/mp4"),
            startMs: Int(time.convertScale(1000, method: .roundHalfAwayFromZero).value), durationMs: 0,
            frameRate: format.frameRate, width: format.width, height: format.height, codec: .h264,
            hasAudio: format.hasAudio, finalized: false)
        try journal.beginSegment(segment, after: gap) // WAL intent precedes file creation.
        self.segment = segment
        self.attempt = attempt // Callbacks can outlive the writer. Empty attempts reuse the same segment index.
    }

    /// Do not create an empty original if the camera is interrupted before its first frame.
    private func beginWriting(firstPicture: CMTime) throws {
        guard let journal, let preset, let format, let folder = sessionFolder, var segment,
              firstPicture.isNumeric else { throw CaptureError.invalidState }
        let startMs = Int(firstPicture.convertScale(1000, method: .roundHalfAwayFromZero).value)
        if startMs > segment.startMs {
            try journal.resolveEmptySegment(segment, firstPictureMs: startMs)
            segment.startMs = startMs
            self.segment = segment
            latestVideoTime = CMTime(value: Int64(startMs), timescale: 1000)
        }
        let destination = folder.appendingPathComponent(segment.file.path)
        let rootPath = folder.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        guard destination.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(rootPath) else { throw CaptureError.storageUnavailable }
        writer = try CaptureSegmentWriter(url: destination, segment: segment,
                                          preset: preset, format: format, sessionStart: firstPicture, journal: journal,
                                          startWriting: startWriting)
    }

    private func closeSegment(_ writer: CaptureSegmentWriter?, segment: SessionSegment) async throws {
        guard let writer else {
            try journal?.resolveEmptySegment(segment, firstPictureMs: nil)
            return
        }
        do { try await writer.finish() }
        catch {
            // Retain the descriptor, but leave the failed interrupt visible and paused.
            // Resume must re-sync, decode and journal this exact original before proceeding.
            if writer.completedOutputBytes != nil {
                queue.sync { closedAwaitingVerification = (writer, segment) }
            }
            throw error
        }
        queue.sync { closedAwaitingVerification = (writer, segment) }
        try await verifyClosedSegment(writer, segment: segment)
    }
    private func verifyClosedSegment(_ writer: CaptureSegmentWriter, segment: SessionSegment) async throws {
        try writer.synchronizeMediaLocation()
        guard let folder = queue.sync(execute: { sessionFolder }), let journal = queue.sync(execute: { journal }) else { throw CaptureError.invalidState }
        let url = folder.appendingPathComponent(segment.file.path)
        let decoded = try await decodeSegment(url)
        try writer.synchronizeMediaLocation()
        let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard writer.completedOutputBytes == bytes else { throw CaptureError.storageUnavailable }
        let confirmed = CMTimeAdd(CMTime(value: Int64(segment.startMs), timescale: 1000), decoded.duration)
        try journal.confirmDurableMedia(segmentID: segment.id, segmentDurationMs: Int(decoded.duration.convertScale(1000, method: .roundHalfAwayFromZero).value),
            sessionTime: MediaTime(value: confirmed.value, timescale: confirmed.timescale), bytes: bytes)
        try journal.finalizeSegment(id: segment.id)
        queue.sync { closedAwaitingVerification = nil }
    }
    private func makeStatus() -> CaptureStatus {
        CaptureStatus(phase: phase, recordingTime: try? MediaTime(value: latestVideoTime.value, timescale: latestVideoTime.timescale),
                      savedThrough: journal?.snapshot().lastConfirmedMediaTime, sourceLabel: source.label, budget: lastBudget,
                      helpersMayRun: lastBudget?.thermalState == .nominal,
                      previewMode: (lastBudget?.thermalState == .serious || lastBudget?.thermalState == .critical || lastBudget?.thermalState == .shutdown) ? .courtMode : lastBudget?.thermalState == .fair ? .dimmed : .normal,
                      gaps: journal?.snapshot().gaps ?? [],
                      interruption: phase == .paused ? pendingGap.flatMap { $0.reason == .userPaused ? nil : $0 } : nil)
    }
    private func emitStatus() { let status = makeStatus(); for continuation in continuations.values { continuation.yield(status) } }
}
