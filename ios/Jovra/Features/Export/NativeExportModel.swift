import Foundation
import JovraCore
import JovraMedia
import Observation

/// Done means the shared store acknowledged the four durable files and their historical version.
@MainActor @Observable
final class NativeExportModel {
    enum Edge: Sendable { case start, end }

    /// A clip estimated above this asks before it is written: it stays on the device and uses that much space.
    nonisolated static let defaultLargeClipBytes = 500_000_000
    /// One tap, or one VoiceOver swipe, moves a time by half a second (the Playback settings' roll step).
    nonisolated static let nudgeMs = RallyRolls.sessionRollStepMs
    /// The shortest range the controls leave: the tenth of a second the times are shown with.
    nonisolated static let minimumLengthMs = 100

    private(set) var document: SessionDocument?
    private(set) var selectedSegmentID: String?
    /// The range that will be exported, on the session clock, always inside the selected segment.
    private(set) var range: MediaRange?
    /// The point the sheet was opened from, when its range could be used.
    private(set) var pointClip: PointClip?
    /// Why the point the sheet was opened from could not be used.
    private(set) var pointProblem: PointClipProblem?
    private(set) var package: LocalExportPackage?
    private(set) var currentVersion: Int?
    private(set) var isWorking = false
    private(set) var error: String?
    private(set) var awaitingLargeClipConfirmation = false
    var includeAudio = false
    @ObservationIgnored let largeClipBytes: Int
    @ObservationIgnored private var library: LocalCaptureLibrary?
    @ObservationIgnored private var session: SessionID?
    @ObservationIgnored private var generation = UUID()

    init(largeClipBytes: Int = NativeExportModel.defaultLargeClipBytes) {
        self.largeClipBytes = largeClipBytes
    }

    var segments: [SessionSegment] {
        document?.recording.segments.filter {
            $0.finalized && $0.startMs >= 0 && $0.durationMs > 0 && !$0.startMs.addingReportingOverflow($0.durationMs).overflow
        }.sorted { $0.index < $1.index } ?? []
    }
    var selectedSegment: SessionSegment? { segments.first { $0.id == selectedSegmentID } }
    var isStale: Bool? {
        guard let package, let currentVersion else { return nil }
        return currentVersion > package.eventLogVersion
    }
    var canExport: Bool {
        !isWorking && document?.recording.mediaAvailable == true && range != nil && selectedSegment != nil
    }
    /// The original's bytes in proportion to the range. An estimate: the exporter may keep or drop audio.
    var estimatedBytes: Int? {
        guard let segment = selectedSegment, let range, let bytes = segment.file.bytes, bytes > 0 else { return nil }
        return Int((Double(bytes) * Double(range.toMs - range.fromMs) / Double(segment.durationMs)).rounded(.up))
    }
    var isLargeClip: Bool { (estimatedBytes ?? 0) > largeClipBytes }

    func open(library: LocalCaptureLibrary, session: SessionID, point: PointID? = nil) async {
        generation = UUID(); let token = generation
        self.library = library; self.session = session
        document = nil; selectedSegmentID = nil; range = nil; pointClip = nil; pointProblem = nil
        package = nil; currentVersion = nil; error = nil; awaitingLargeClipConfirmation = false; includeAudio = false
        isWorking = true
        defer { if generation == token { isWorking = false } }
        do {
            let loaded = try await library.load(session)
            guard generation == token else { return }
            document = loaded
            currentVersion = loaded.match?.log.map(\.seq).max() ?? 0
            guard let first = segments.first, loaded.recording.mediaAvailable else {
                error = String(localized: "No playable original is available for this export.", table: "Export"); return
            }
            guard let point else { choose(first.id); return }
            switch PointClip.resolve(point, document: loaded, segments: segments) {
            case .success(let clip):
                pointClip = clip
                selectedSegmentID = clip.segmentID
                range = clip.range
            case .failure(let problem):
                pointProblem = problem
                choose(first.id)
            }
        } catch {
            if generation == token { self.error = String(localized: "Couldn't open this session for export. Reopen the session to try again.", table: "Export") }
        }
    }

    /// Selects a complete segment, whole.
    func select(_ id: String) {
        guard !isWorking else { return }
        choose(id)
    }

    /// Returns to the range the sheet opened on for its point.
    func usePointRange() {
        guard !isWorking, let pointClip else { return }
        selectedSegmentID = pointClip.segmentID
        update(pointClip.range)
    }

    func canNudge(_ edge: Edge, by delta: Int) -> Bool {
        guard let range else { return false }
        return nudged(edge, by: delta, in: range) != range
    }

    func nudge(_ edge: Edge, by delta: Int) {
        guard !isWorking, let range else { return }
        let next = nudged(edge, by: delta, in: range)
        if next != range { update(next) }
    }

    /// Exports the range, or first asks when the clip is estimated over `largeClipBytes`.
    func export() async {
        guard canExport else { return }
        if isLargeClip { awaitingLargeClipConfirmation = true; return }
        await write()
    }

    func confirmLargeClip() async {
        guard awaitingLargeClipConfirmation else { return }
        awaitingLargeClipConfirmation = false
        await write()
    }

    func cancelLargeClip() { awaitingLargeClipConfirmation = false }

    func refreshCurrentVersion() async {
        guard let library, let session else { return }
        let token = generation
        do {
            let latest = try await library.load(session)
            if generation == token { currentVersion = latest.match?.log.map(\.seq).max() ?? 0 }
        } catch { if generation == token { currentVersion = nil } }
    }

    private func write() async {
        guard canExport, let library, let session, let range, let segment = selectedSegment else { return }
        package = nil; error = nil
        guard range.toMs > range.fromMs, range.fromMs >= segment.startMs, range.toMs - segment.startMs <= segment.durationMs else {
            error = String(localized: "Choose a start and end inside one complete segment.", table: "Export"); return
        }
        let token = generation
        isWorking = true
        defer { if generation == token { isWorking = false } }
        do {
            let result = try await library.exportClip(session, range: range, includeAudio: includeAudio)
            guard generation == token else { return }
            package = result
            await refreshCurrentVersion()
        } catch {
            if generation == token { self.error = String(localized: "Couldn't confirm the export was saved. Reopen this session before trying again.", table: "Export") }
        }
    }

    private func choose(_ id: String) {
        guard let segment = segments.first(where: { $0.id == id }) else { return }
        selectedSegmentID = id
        update(MediaRange(fromMs: segment.startMs, toMs: segment.startMs + segment.durationMs))
    }

    /// A new range makes any finished package and error stale.
    private func update(_ next: MediaRange) {
        range = next; package = nil; error = nil
    }

    /// Moves one edge, never outside the selected segment, never closer than `minimumLengthMs` to the other edge,
    /// and never in the opposite direction to the nudge.
    private func nudged(_ edge: Edge, by delta: Int, in range: MediaRange) -> MediaRange {
        guard let segment = selectedSegment else { return range }
        let segmentEnd = segment.startMs + segment.durationMs
        switch edge {
        case .start:
            let upper = max(segment.startMs, range.toMs - Self.minimumLengthMs)
            let from = min(max(range.fromMs + delta, segment.startMs), upper)
            return MediaRange(fromMs: delta >= 0 ? max(from, range.fromMs) : min(from, range.fromMs), toMs: range.toMs)
        case .end:
            let lower = min(segmentEnd, range.fromMs + Self.minimumLengthMs)
            let to = min(max(range.toMs + delta, lower), segmentEnd)
            return MediaRange(fromMs: range.fromMs, toMs: delta >= 0 ? max(to, range.toMs) : min(to, range.toMs))
        }
    }
}
