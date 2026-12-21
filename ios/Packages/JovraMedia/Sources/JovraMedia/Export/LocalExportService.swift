import AVFoundation
import Darwin
import Foundation
import JovraCore

public enum LocalExportError: Error, Equatable, Sendable {
    case invalidRange, noPlayableSegment, unsafePath, filesystem(Int32)
}
public enum LocalExportProgress: Equatable, Sendable { case artifactsReady }
public struct LocalExportPackage: Sendable {
    public let directory: URL
    public let videoFrames: Int
    public let eventLogVersion: Int
    public let includesAudio: Bool
    public var clip: URL { directory.appendingPathComponent("clip.mp4") }
    public var sessionJSON: URL { directory.appendingPathComponent("session.json") }
    public var pointsCSV: URL { directory.appendingPathComponent("points.csv") }
    public var statsCSV: URL { directory.appendingPathComponent("stats.csv") }
}

/// A session's original recording, ready to hand to Photos or Files: every finalized segment's untouched file in
/// recording order (a paused recording has one per stretch).
public struct SessionOriginal: Sendable {
    public let files: [URL]
    public let includesAudio: Bool
    /// The recording's length when it was saved; nil when the document does not hold one.
    public let durationMs: Int?
    public let eventLogVersion: Int
}

/// Export data for one session: the session JSON and the points and stats CSVs, named after the session's title.
public struct SessionDataFiles: Sendable {
    public let sessionJSON: URL
    public let pointsCSV: URL
    public let statsCSV: URL
    public let eventLogVersion: Int
    public var files: [URL] { [sessionJSON, pointsCSV, statsCSV] }
}

/// One local range and an immutable data snapshot, using the existing single-writer store.
/// No originals are rewritten. Failed work stays unregistered for inspection/safe retry.
public actor LocalExportService {
    private let store: SessionStore
    private let library: MediaLibrary
    public init(store: SessionStore) { self.store = store; self.library = MediaLibrary(store: store) }

    /// `destination` is where the clip is going: one kept in JOVRA with its audio is passed through, any other is
    /// re-encoded (`ClipEncoding.for`). The package itself always stays in the session folder, recorded as `app`.
    public func export(sessionID: String, range: MediaRange, includeAudio: Bool = false,
                       destination: SessionExportRecordDestination = .app,
                       onProgress: @Sendable (LocalExportProgress) async throws -> Void = { _ in }) async throws -> LocalExportPackage {
        try Task.checkCancellation()
        let snapshot = try await store.load(sessionID)
        guard range.fromMs >= 0, range.toMs > range.fromMs else { throw LocalExportError.invalidRange }
        let candidates = snapshot.recording.segments.filter { segment in
            segment.finalized && segment.startMs >= 0 && range.fromMs >= segment.startMs &&
            range.toMs - segment.startMs <= segment.durationMs
        }
        guard snapshot.recording.mediaAvailable, candidates.count == 1,
              let segment = candidates.first else { throw LocalExportError.noPlayableSegment }
        guard segment.file.path.hasPrefix("originals/") else { throw LocalExportError.unsafePath }
        let data = try DataExporter.exportSession(snapshot) // Precedes its own export records.
        let version = snapshot.match?.log.map(\.seq).max() ?? 0
        let folder = try await library.recordingFolder(sessionID: sessionID)
        let folderIdentity = try DurableDirectory.identity(of: folder)
        let source = try await library.fileURL(sessionID: sessionID, relativePath: segment.file.path)
        let localRange = try await Self.sourceRange(range, segment: segment, source: source)
        let exports = folder.appendingPathComponent("exports", isDirectory: true)
        let exportsIdentity = try DurableDirectory.identity(of: exports)
        let id = UUID().uuidString
        let directory = exports.appendingPathComponent(id, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: directory.path) else { throw LocalExportError.unsafePath }
        try DurableDirectory.create(at: directory)
        let directoryIdentity = try DurableDirectory.identity(of: directory)
        let package = LocalExportPackage(directory: directory, videoFrames: 0, eventLogVersion: version, includesAudio: false)
        let result = try await ClipExporter.exportClip(source: source, range: localRange,
            destination: package.clip, includeAudio: includeAudio,
            savedRotation: snapshot.recording.mode == .import ? segment.rotationDegrees : nil,
            encoding: ClipEncoding.for(destination: destination, includeAudio: includeAudio))
        try write(data.sessionJSON, to: package.sessionJSON)
        try write(data.pointsCSV, to: package.pointsCSV)
        try write(data.statsCSV, to: package.statsCSV)
        func confirmDirectories() throws {
            try DurableDirectory.synchronize(directory, matching: directoryIdentity)
            try DurableDirectory.synchronize(exports, matching: exportsIdentity)
            try DurableDirectory.synchronize(folder, matching: folderIdentity)
        }
        try confirmDirectories()
        try await onProgress(.artifactsReady)
        try Task.checkCancellation()
        try confirmDirectories()
        let clipBytes = try FileManager.default.attributesOfItem(atPath: package.clip.path)[.size] as? NSNumber
        guard let clipBytes, clipBytes.int64Value > 0 else { throw LocalExportError.unsafePath }
        let createdAt = Date.now.ISO8601Format()
        let prefix = "exports/\(id)/"
        let clipFile = RecordFileReference(path: prefix + "clip.mp4", mimeType: "video/mp4", bytes: clipBytes.intValue)
        let jsonFile = RecordFileReference(path: prefix + "session.json", mimeType: "application/json", bytes: data.sessionJSON.count)
        let artifacts = [clipFile, jsonFile,
            RecordFileReference(path: prefix + "points.csv", mimeType: "text/csv", bytes: data.pointsCSV.count),
            RecordFileReference(path: prefix + "stats.csv", mimeType: "text/csv", bytes: data.statsCSV.count)]
        let records = [
            SessionExportRecord(id: id + "-clip", kind: .clip, createdAt: createdAt,
                eventLogVersion: version, includesAudio: result.includesAudio, range: range, destination: .app,
                file: clipFile, status: .done),
            SessionExportRecord(id: id + "-data", kind: .sessionData, createdAt: createdAt,
                eventLogVersion: version, includesAudio: false, destination: .app,
                file: jsonFile, status: .done)
        ]
        try await store.recordExports(records, artifacts: artifacts, for: sessionID, expectedFolderIdentity: folderIdentity)
        return LocalExportPackage(directory: directory, videoFrames: result.videoFrames,
                                  eventLogVersion: version, includesAudio: result.includesAudio)
    }

    /// The original files for Save original. Refused when no finalized original is on this iPhone.
    public func original(sessionID: String) async throws -> SessionOriginal {
        let document = try await store.load(sessionID)
        let segments = document.recording.segments.filter { $0.finalized && $0.file.path.hasPrefix("originals/") }
            .sorted { $0.index < $1.index }
        guard document.recording.mediaAvailable, !segments.isEmpty else { throw LocalExportError.noPlayableSegment }
        var files: [URL] = []
        for segment in segments { files.append(try await library.fileURL(sessionID: sessionID, relativePath: segment.file.path)) }
        return SessionOriginal(files: files, includesAudio: segments.contains { $0.hasAudio == true },
                               durationMs: document.recording.durationMs,
                               eventLogVersion: document.match?.log.map(\.seq).max() ?? 0)
    }

    /// Writes Export data into `folder` (created if needed): `<title>.session.json`, `<title>.points.csv` and
    /// `<title>.stats.csv` from one snapshot through `DataExporter`. Existing files are never replaced.
    public func writeSessionData(sessionID: String, into folder: URL) async throws -> SessionDataFiles {
        let snapshot = try await store.load(sessionID)
        let data = try DataExporter.exportSession(snapshot)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = Self.fileStem(snapshot.title)
        let files = SessionDataFiles(sessionJSON: folder.appendingPathComponent("\(name).session.json"),
                                     pointsCSV: folder.appendingPathComponent("\(name).points.csv"),
                                     statsCSV: folder.appendingPathComponent("\(name).stats.csv"),
                                     eventLogVersion: snapshot.match?.log.map(\.seq).max() ?? 0)
        try write(data.sessionJSON, to: files.sessionJSON)
        try write(data.pointsCSV, to: files.pointsCSV)
        try write(data.statsCSV, to: files.statsCSV)
        return files
    }

    /// Records a copy that left JOVRA (Photos, Files or a share) once it is saved there.
    @discardableResult
    public func recordSaved(_ kind: SessionExportRecordKind, sessionID: String, destination: SessionExportRecordDestination,
                            eventLogVersion: Int, includesAudio: Bool, range: MediaRange? = nil) async throws -> SessionExportRecord {
        let record = SessionExportRecord(id: UUID().uuidString, kind: kind, createdAt: Date.now.ISO8601Format(),
                                         eventLogVersion: eventLogVersion, includesAudio: includesAudio, range: range,
                                         destination: destination, status: .done)
        try await store.recordExternalExport(record, for: sessionID)
        return record
    }

    /// A file name from the session's title: "Jon vs Alex" becomes "jon-vs-alex"; "session" when nothing is left.
    static func fileStem(_ title: String) -> String {
        let words = title.lowercased().split { !($0.isLetter || $0.isNumber) }
        let stem = words.joined(separator: "-")
        return stem.isEmpty ? "session" : String(stem.prefix(80))
    }

    /// Only the saved endpoint represents a rounded video boundary. User cuts inside the
    /// segment retain their millisecond positions, and ClipExporter still enforces exact bounds.
    private static func sourceRange(_ range: MediaRange, segment: SessionSegment,
                                    source: URL) async throws -> CMTimeRange {
        let start = CMTime(value: Int64(range.fromMs - segment.startMs), timescale: 1000)
        let endMs = Int64(range.toMs - segment.startMs)
        var end = CMTime(value: endMs, timescale: 1000)
        if endMs == segment.durationMs {
            let asset = AVURLAsset(url: source)
            guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw ClipExportError.noVideo }
            let duration = try await video.load(.timeRange).duration
            if duration.isNumeric, duration.convertScale(1000, method: .roundHalfAwayFromZero).value == endMs {
                end = duration
            }
        }
        return CMTimeRange(start: start, end: end)
    }

    private func write(_ data: Data, to url: URL) throws {
        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw LocalExportError.filesystem(errno) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        try handle.write(contentsOf: data); try handle.synchronize(); try handle.close()
    }
}
