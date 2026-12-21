import Foundation
import JovraCore
import JovraMedia
import Observation

/// Done means the shared store acknowledged the four durable files and their historical version. A copy saved to
/// Photos or Files is recorded only after Photos or the Files sheet reports it saved (T36).
@MainActor @Observable
final class NativeExportModel {
    enum Edge: Sendable { case start, end }
    /// What the clip covers: the point the sheet opened on, a chosen range, or the whole video (segment).
    enum Span: String, CaseIterable, Identifiable, Sendable {
        case point, range, whole
        var id: String { rawValue }
    }
    /// The save in progress, which the progress line names.
    enum Activity: Equatable, Sendable {
        case clip(SessionExportRecordDestination)
        case original(SessionExportRecordDestination)
        case data
    }
    /// What a large clip is waiting to do once the player answers: stay in JOVRA (Create export) or go out.
    enum LargeClipAction: Equatable, Sendable {
        case keepInJOVRA
        case save(SessionExportRecordDestination)
    }

    /// A clip estimated above this asks before it is written, wherever it goes: it stays on the device and uses that
    /// much space, and a copy in Photos or Files uses as much again.
    nonisolated static let defaultLargeClipBytes = 500_000_000
    /// The sheet's threshold. Debug UI tests with the fake destinations may lower it (`JOVRA_FAKE_LARGE_CLIP_BYTES`)
    /// so a short fixture counts as large.
    nonisolated static var launchLargeClipBytes: Int {
        #if DEBUG
        if let bytes = FakeExportDestinations.largeClipBytes { return bytes }
        #endif
        return defaultLargeClipBytes
    }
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
    /// The save a large clip is waiting on; nil when nothing is waiting for an answer.
    private(set) var pendingLargeClip: LargeClipAction?
    var awaitingLargeClipConfirmation: Bool { pendingLargeClip != nil }
    var includeAudio = false
    /// The save running now (Photos, Files or the data files); nil while idle.
    private(set) var activity: Activity?
    /// What the last save outside JOVRA did, for the line under the destination buttons.
    private(set) var notice: String?
    /// The session's export list, newest first, each flagged when a later correction made it stale.
    private(set) var history: [ExportHistoryEntry] = []
    /// The player picked Range: the controls stay on Range even when the times match the point or the segment.
    private(set) var prefersRange = false
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored let largeClipBytes: Int
    @ObservationIgnored private var library: LocalCaptureLibrary?
    @ObservationIgnored private var session: SessionID?
    @ObservationIgnored private var generation = UUID()
    /// Where a large clip waiting to go to Photos or Files will be handed over once the player answers.
    @ObservationIgnored private var pendingDelivery: (destinations: ExportDestinations, permissions: any PermissionsCenter)?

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
    /// A clip needs a finalized original; the session's data and its export list do not.
    var hasPlayableOriginal: Bool { document?.recording.mediaAvailable == true && !segments.isEmpty }
    var isBusy: Bool { isWorking || activity != nil }
    var spans: [Span] { pointClip == nil ? [.range, .whole] : Span.allCases }
    var span: Span {
        guard !prefersRange, let range else { return .range }
        if let pointClip, range == pointClip.range { return .point }
        if let segment = selectedSegment, range == MediaRange(fromMs: segment.startMs, toMs: segment.startMs + segment.durationMs) { return .whole }
        return .range
    }

    func choose(span: Span) {
        guard !isBusy else { return }
        switch span {
        case .point: prefersRange = false; usePointRange()
        case .whole: prefersRange = false; if let selectedSegmentID { choose(selectedSegmentID) }
        case .range: prefersRange = true
        }
    }

    func open(library: LocalCaptureLibrary, session: SessionID, point: PointID? = nil) async {
        generation = UUID(); let token = generation
        self.library = library; self.session = session
        document = nil; selectedSegmentID = nil; range = nil; pointClip = nil; pointProblem = nil
        package = nil; currentVersion = nil; error = nil; cancelLargeClip(); includeAudio = false
        running?.cancel(); running = nil; activity = nil; notice = nil; history = []; prefersRange = false
        isWorking = true
        defer { if generation == token { isWorking = false } }
        do {
            let loaded = try await library.load(session)
            guard generation == token else { return }
            document = loaded
            currentVersion = loaded.match?.log.map(\.seq).max() ?? 0
            history = ExportHistory.entries(for: loaded)
            // With no playable original the clip and Save original say so; the data and the export list stay.
            guard let first = segments.first, loaded.recording.mediaAvailable else { return }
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
        guard !isBusy else { return }
        prefersRange = false
        choose(id)
    }

    /// Returns to the range the sheet opened on for its point.
    func usePointRange() {
        guard !isBusy, let pointClip else { return }
        selectedSegmentID = pointClip.segmentID
        update(pointClip.range)
    }

    func canNudge(_ edge: Edge, by delta: Int) -> Bool {
        guard let range else { return false }
        return nudged(edge, by: delta, in: range) != range
    }

    func nudge(_ edge: Edge, by delta: Int) {
        guard !isBusy, let range else { return }
        let next = nudged(edge, by: delta, in: range)
        if next != range { prefersRange = true; update(next) }
    }

    /// Exports the range, or first asks when the clip is estimated over `largeClipBytes`.
    func export() async {
        guard canExport, activity == nil else { return }
        if isLargeClip { pendingLargeClip = .keepInJOVRA; pendingDelivery = nil; return }
        await write()
    }

    /// The player's yes to a large clip, taken from the alert before it closes.
    struct LargeClipAnswer {
        let action: LargeClipAction
        fileprivate let delivery: (destinations: ExportDestinations, permissions: any PermissionsCenter)?
    }

    /// Takes the yes at once. The alert clears its binding (`cancelLargeClip`) as it closes, before any `Task` the
    /// button starts can run, so the answer must be taken synchronously in the button's action.
    func acceptLargeClip() -> LargeClipAnswer? {
        guard let action = pendingLargeClip else { return nil }
        let answer = LargeClipAnswer(action: action, delivery: pendingDelivery)
        cancelLargeClip()
        return answer
    }

    /// The clip goes where it was headed.
    func perform(_ answer: LargeClipAnswer?) async {
        guard let answer else { return }
        switch answer.action {
        case .keepInJOVRA:
            await write()
        case .save(let destination):
            guard let delivery = answer.delivery else { return }
            startClipSave(to: destination, destinations: delivery.destinations, permissions: delivery.permissions)
        }
    }

    func confirmLargeClip() async { await perform(acceptLargeClip()) }

    func cancelLargeClip() { pendingLargeClip = nil; pendingDelivery = nil }

    func refreshCurrentVersion() async {
        guard let library, let session else { return }
        let token = generation
        do {
            let latest = try await library.load(session)
            if generation == token {
                currentVersion = latest.match?.log.map(\.seq).max() ?? 0
                document = latest
                history = ExportHistory.entries(for: latest)
            }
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

    // MARK: Saving outside JOVRA (T36)

    /// Renders the chosen clip and adds it to Photos (add-only) or offers it to Files. A large clip first asks, as
    /// Create export does; nothing is rendered, requested or recorded before the answer.
    func saveClip(to destination: SessionExportRecordDestination, destinations: ExportDestinations,
                  permissions: any PermissionsCenter) {
        guard canExport, activity == nil, destination != .app else { return }
        if isLargeClip {
            pendingLargeClip = .save(destination)
            pendingDelivery = (destinations, permissions)
            return
        }
        startClipSave(to: destination, destinations: destinations, permissions: permissions)
    }

    private func startClipSave(to destination: SessionExportRecordDestination, destinations: ExportDestinations,
                               permissions: any PermissionsCenter) {
        guard canExport, destination != .app, let library, let session, let range else { return }
        let audio = includeAudio
        start(.clip(destination)) {
            let package = try await library.exportClip(session, range: range, includeAudio: audio, destination: destination)
            try Task.checkCancellation()
            let saved = try await Self.deliver([package.clip], to: destination, destinations: destinations, permissions: permissions)
            guard saved else { return false }
            try await library.recordSaved(.clip, for: session, destination: destination,
                                          eventLogVersion: package.eventLogVersion, includesAudio: package.includesAudio, range: range)
            return true
        }
    }

    /// Hands over the untouched original files, every segment in order.
    func saveOriginal(to destination: SessionExportRecordDestination, destinations: ExportDestinations,
                      permissions: any PermissionsCenter) {
        guard hasPlayableOriginal, destination != .app, let library, let session else { return }
        start(.original(destination)) {
            let original = try await library.original(session)
            let saved = try await Self.deliver(original.files, to: destination, destinations: destinations, permissions: permissions)
            guard saved else { return false }
            try await library.recordSaved(.original, for: session, destination: destination,
                                          eventLogVersion: original.eventLogVersion, includesAudio: original.includesAudio)
            return true
        }
    }

    /// Writes the session JSON and the points and stats CSVs and offers all three to Files.
    func exportData(destinations: ExportDestinations) {
        guard document != nil, let library, let session else { return }
        start(.data) {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ExportData/\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let data = try await library.writeSessionData(session, into: folder)
            let saved = try await Self.deliver(data.files, to: .files, destinations: destinations, permissions: nil)
            guard saved else { return false }
            try await library.recordSaved(.sessionData, for: session, destination: .files,
                                          eventLogVersion: data.eventLogVersion, includesAudio: false)
            return true
        }
    }

    /// Stops the running save, for example when JOVRA leaves the screen: nothing is recorded, and the player is told
    /// to start again (background continuation is not built).
    func cancelRunningSave(becauseJOVRAClosed: Bool) {
        guard let running else { return }
        running.cancel()
        self.running = nil
        activity = nil
        notice = nil
        if becauseJOVRAClosed {
            error = String(localized: "The export stopped because JOVRA left the screen. Nothing was saved. Start it again.", table: "Export")
        }
    }

    private enum DeliveryProblem: Error { case photosNotAllowed, photosFailed, filesUnavailable }

    /// True when the destination reports the files saved, false when the player cancelled the Files sheet.
    private static func deliver(_ files: [URL], to destination: SessionExportRecordDestination, destinations: ExportDestinations,
                                permissions: (any PermissionsCenter)?) async throws -> Bool {
        switch destination {
        case .photos:
            guard let permissions else { throw DeliveryProblem.photosNotAllowed }
            switch try await PhotosExport.save(files, center: permissions, photos: destinations.photos) {
            case .saved: return true
            case .notAllowed: throw DeliveryProblem.photosNotAllowed
            case .failed: throw DeliveryProblem.photosFailed
            }
        case .files:
            switch await destinations.files.export(files) {
            case .saved: return true
            case .cancelled: return false
            case .unavailable: throw DeliveryProblem.filesUnavailable
            }
        case .share, .app:
            return false
        }
    }

    private func start(_ next: Activity, _ work: @escaping @MainActor () async throws -> Bool) {
        guard running == nil, !isWorking else { return }
        let token = generation
        activity = next; notice = nil; error = nil
        running = Task { [weak self] in
            let outcome: Result<Bool, Error>
            do { outcome = .success(try await work()) } catch { outcome = .failure(error) }
            guard let self, self.generation == token, !Task.isCancelled else { return }
            // The export list is reloaded before the save reads as finished, so a finished save always lists itself.
            await self.refreshCurrentVersion()
            guard self.generation == token, !Task.isCancelled else { return }
            self.running = nil
            self.activity = nil
            switch outcome {
            case .success(true): self.notice = Self.savedNotice(next)
            case .success(false): self.notice = String(localized: "Nothing was saved.", table: "Export")
            case .failure(let error): self.error = Self.message(for: error, activity: next)
            }
        }
    }

    private static func savedNotice(_ activity: Activity) -> String {
        switch activity {
        case .clip(.photos): String(localized: "Clip added to Photos.", table: "Export")
        case .clip: String(localized: "Clip saved to Files.", table: "Export")
        case .original(.photos): String(localized: "Original added to Photos.", table: "Export")
        case .original: String(localized: "Original saved to Files.", table: "Export")
        case .data: String(localized: "Session data saved to Files.", table: "Export")
        }
    }

    private static func message(for error: Error, activity: Activity) -> String {
        switch error {
        case DeliveryProblem.photosNotAllowed:
            String(localized: "Photos access is off. Allow JOVRA to add photos in Settings, or save to Files instead.", table: "Export")
        case DeliveryProblem.photosFailed:
            String(localized: "Photos didn't save the video. Check the space on this iPhone and try again.", table: "Export")
        case DeliveryProblem.filesUnavailable:
            String(localized: "The Files sheet couldn't open. Try again.", table: "Export")
        case LocalExportError.noPlayableSegment:
            String(localized: "No original video is saved for this session.", table: "Export")
        default:
            activity == .data
                ? String(localized: "Couldn't write the session data. Reopen this session before trying again.", table: "Export")
                : String(localized: "Couldn't confirm the export was saved. Reopen this session before trying again.", table: "Export")
        }
    }
}
