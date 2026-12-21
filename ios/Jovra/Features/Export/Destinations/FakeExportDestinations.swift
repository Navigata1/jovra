#if DEBUG
import CryptoKit
import Foundation
import Synchronization
import SwiftUI

/// UI-test stand-ins for Photos and Files (debug builds only, `JOVRA_FAKE_EXPORT_DESTINATIONS=1`). Photos records
/// each video it is handed; Files really copies each file into a scratch folder and hashes the copy, so a test can
/// tell a full original from a partial one. With `JOVRA_FAKE_PHOTOS_STALL=1` Photos never finishes (until the export
/// is cancelled), so the progress state can be audited. `ExportDestinationsProbe` shows what they recorded.
final class FakeExportDestinations: Sendable {
    static let isEnabled = ProcessInfo.processInfo.environment["JOVRA_FAKE_EXPORT_DESTINATIONS"] == "1"
    static let stallsPhotos = ProcessInfo.processInfo.environment["JOVRA_FAKE_PHOTOS_STALL"] == "1"
    static let shared = FakeExportDestinations()
    /// With the fakes on, `JOVRA_FAKE_LARGE_CLIP_BYTES` lowers the large-clip threshold for the sheet.
    static let largeClipBytes: Int? = isEnabled
        ? ProcessInfo.processInfo.environment["JOVRA_FAKE_LARGE_CLIP_BYTES"].flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
        : nil

    struct SavedFile: Equatable, Sendable {
        let name: String
        let bytes: Int
        let sha256: String
    }

    private struct Record { var photos: [SavedFile] = []; var files: [SavedFile] = [] }
    private let record = Mutex(Record())

    var photos: [SavedFile] { record.withLock { $0.photos } }
    var files: [SavedFile] { record.withLock { $0.files } }

    @MainActor var destinations: ExportDestinations {
        ExportDestinations(photos: FakePhotos(owner: self), files: FakeFiles(owner: self))
    }

    fileprivate func added(_ saved: [SavedFile], toPhotos: Bool) {
        record.withLock { toPhotos ? $0.photos.append(contentsOf: saved) : $0.files.append(contentsOf: saved) }
    }

    static func describe(_ url: URL) throws -> SavedFile {
        let data = try Data(contentsOf: url)
        return SavedFile(name: url.lastPathComponent, bytes: data.count,
                         sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    }
}

private struct FakePhotos: PhotosVideoSaving {
    let owner: FakeExportDestinations
    func addVideos(_ files: [URL]) async throws {
        if FakeExportDestinations.stallsPhotos {
            while true { try await Task.sleep(for: .seconds(1)) }
        }
        owner.added(try files.map(FakeExportDestinations.describe), toPhotos: true)
    }
}

@MainActor private struct FakeFiles: FilesExporting {
    let owner: FakeExportDestinations
    func export(_ files: [URL]) async -> FilesExportOutcome {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FakeFiles/\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var saved: [FakeExportDestinations.SavedFile] = []
            for file in files {
                let copy = folder.appendingPathComponent(file.lastPathComponent)
                try FileManager.default.copyItem(at: file, to: copy)
                saved.append(try FakeExportDestinations.describe(copy))
            }
            owner.added(saved, toPhotos: false)
            return .saved
        } catch {
            return .unavailable
        }
    }
}

/// One accessibility element a UI test reads: the add-only Photos requests, any other permission request, and
/// every file handed to Photos or copied to Files (name, bytes, SHA-256).
struct ExportDestinationsProbe: View {
    var body: some View {
        if FakeExportDestinations.isEnabled {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                // Readable text, so the accessibility audit can measure it like any other label.
                Text(verbatim: "Test destinations: \(FakeExportDestinations.shared.photos.count + FakeExportDestinations.shared.files.count) saved")
                    .font(.jovraCaption)
                    .foregroundStyle(.jovra(.textPrimary))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(Text(verbatim: "Export destinations"))
                    .accessibilityValue(Text(verbatim: summary))
                    .accessibilityIdentifier("harness.exportDestinations")
            }
        }
    }

    private var summary: String {
        let requests = (PermissionsCenterKey.defaultValue as? InjectedPermissionsCenter)?.injected.requests ?? []
        let addOnly = requests.filter { $0 == .photosAdd }.count + PermissionRequestLog.all.filter { $0 == .photosAdd }.count
        let other = requests.count + PermissionRequestLog.all.count - addOnly
        func list(_ files: [FakeExportDestinations.SavedFile]) -> String {
            files.map { "\($0.name):\($0.bytes):\($0.sha256)" }.joined(separator: ",")
        }
        let fake = FakeExportDestinations.shared
        return "photosAddRequests=\(addOnly);otherRequests=\(other);photos=\(list(fake.photos));files=\(list(fake.files))"
    }
}
#endif
