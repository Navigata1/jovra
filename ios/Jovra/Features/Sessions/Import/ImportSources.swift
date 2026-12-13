import CoreTransferable
import Foundation
import JovraCore
import JovraMedia
import Synchronization
import UniformTypeIdentifiers

/// The three source tiles on "Bring your game in" (story 101).
enum ImportSourceKind: String, CaseIterable, Identifiable {
    case photos, files, drive

    var id: String { rawValue }

    var title: String {
        switch self {
        case .photos: String(localized: "Photos", table: "Sessions.Import")
        case .files: String(localized: "Files", table: "Sessions.Import")
        case .drive: String(localized: "Google Drive", table: "Sessions.Import")
        }
    }

    var subtitle: String {
        switch self {
        case .photos: String(localized: "Videos from your library", table: "Sessions.Import")
        case .files: String(localized: "From your device", table: "Sessions.Import")
        case .drive: String(localized: "Your JOVRA archive", table: "Sessions.Import")
        }
    }

    /// SF Symbols only: no third-party logos (CLAUDE.md rule 6).
    var symbol: String {
        switch self {
        case .photos: "photo.on.rectangle"
        case .files: "doc"
        case .drive: "externaldrive.badge.icloud"
        }
    }

    var origin: SessionRecordingImportSource? {
        switch self {
        case .photos: .photos
        case .files: .files
        case .drive: nil
        }
    }
}

extension SessionRecordingImportSource {
    var displayName: String {
        switch self {
        case .photos: ImportSourceKind.photos.title
        case .files: ImportSourceKind.files.title
        case .googleDrive: ImportSourceKind.drive.title
        }
    }
}

extension SessionRecording {
    var importedDate: Date? {
        guard mode == .import, let startedAt else { return nil }
        return (try? Date(startedAt, strategy: .iso8601))
            ?? (try? Date(startedAt, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }
}

/// App-owned temporary folders for files the Photos picker hands over. The picker deletes its own copy when
/// the transfer handler returns, so each file is copied here inside the handler and removed after import.
enum ImportInbox {
    private struct Transfer: Sendable {
        let root: DurableDirectory.Identity
        let folder: DurableDirectory.Identity
    }
    private static let active = Mutex<[String: Transfer]>([:])

    static var root: URL { FileManager.default.temporaryDirectory.appendingPathComponent("ImportInbox", isDirectory: true) }

    static func newFolder(in directory: URL = root) throws -> URL {
        sweep()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let parent = try DurableDirectory.identity(of: directory)
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let transfer = Transfer(root: parent, folder: try DurableDirectory.identity(of: folder))
        active.withLock { $0[folder.standardizedFileURL.path] = transfer }
        return folder
    }

    static func copyReceivedFile(_ source: URL) throws -> URL {
        let destination = try newFolder().appendingPathComponent(source.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: source, to: destination)
            return destination
        } catch {
            remove([destination])
            throw error
        }
    }

    static func remove(_ urls: [URL]) {
        for url in urls where url.isFileURL {
            let folder = url.standardizedFileURL.deletingLastPathComponent()
            guard UUID(uuidString: folder.lastPathComponent) != nil,
                  folder.deletingLastPathComponent().path == root.standardizedFileURL.path,
                  let transfer = active.withLock({ $0.removeValue(forKey: folder.path) }),
                  (try? DurableDirectory.identity(of: root)) == transfer.root,
                  (try? DurableDirectory.identity(of: folder)) == transfer.folder else { continue }
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// All windows share this inbox. Finish sweeping once, before any new transfer can create a folder.
    private static let launchSweep: Void = removeAbandonedFolders(in: root)

    static func sweep() { _ = launchSweep }

    static func removeAbandonedFolders(in directory: URL) {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let identity = try? DurableDirectory.identity(of: directory),
              let folders = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) else { return }
        for folder in folders where UUID(uuidString: folder.lastPathComponent) != nil {
            guard let values = try? folder.resourceValues(forKeys: keys),
                  values.isDirectory == true, values.isSymbolicLink == false else { continue }
            guard (try? DurableDirectory.identity(of: directory)) == identity else { return }
            try? fm.removeItem(at: folder)
        }
    }
}

/// A video from the system Photos picker, copied out inside the transfer handler. The picker runs out of
/// process, so JOVRA never asks for Photos library access (story 102).
struct PickedVideo: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            return try PickedVideo(url: ImportInbox.copyReceivedFile(received.file))
        }
    }
}

#if DEBUG
/// UI-test seam behind `-importSelection`: paths prefixed `cloud:` report "not downloaded" for six seconds
/// after first being asked, then become available, like an iCloud Drive file arriving.
actor SimulatedImportAvailability: ImportSourceAvailability {
    private let cloudPaths: Set<String>
    private var firstAsked: [String: ContinuousClock.Instant] = [:]
    private let delay: Duration

    init(cloudPaths: Set<String>, delay: Duration = .seconds(6)) {
        self.cloudPaths = cloudPaths
        self.delay = delay
    }

    func status(of url: URL) async -> ImportSourceStatus {
        guard cloudPaths.contains(url.path) else { return .available }
        let start = firstAsked[url.path] ?? .now
        firstAsked[url.path] = start
        return ContinuousClock.now - start < delay ? .notDownloaded : .available
    }

    func requestDownload(of url: URL) async {}

    /// The selection the launch argument names, with its cloud-only paths.
    static func selection(_ entries: [String]) -> (urls: [URL], cloud: Set<String>) {
        var urls: [URL] = [], cloud: Set<String> = []
        for entry in entries {
            if entry.hasPrefix("cloud:") {
                let url = URL(fileURLWithPath: String(entry.dropFirst("cloud:".count)))
                urls.append(url)
                cloud.insert(url.path)
            } else {
                urls.append(URL(fileURLWithPath: entry))
            }
        }
        return (urls, cloud)
    }
}
#endif
