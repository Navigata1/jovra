import Foundation
import Photos
import UIKit

/// Adds finished videos to the photo library. JOVRA only adds: it never reads, lists or changes what is there.
protocol PhotosVideoSaving: Sendable {
    func addVideos(_ files: [URL]) async throws
}

/// What happened to a copy offered to the Files app.
enum FilesExportOutcome: Equatable, Sendable {
    case saved, cancelled, unavailable
}

/// Offers files to the system's Files export sheet ("Save to Files"), which copies them where the player chooses.
@MainActor protocol FilesExporting: Sendable {
    func export(_ files: [URL]) async -> FilesExportOutcome
}

/// Where exports leave JOVRA: Photos (add-only) and Files. UI tests swap both for recording fakes
/// (`JOVRA_FAKE_EXPORT_DESTINATIONS=1`, debug builds only).
struct ExportDestinations: Sendable {
    var photos: any PhotosVideoSaving
    var files: any FilesExporting

    @MainActor static let live = ExportDestinations(photos: LivePhotosLibrary(), files: LiveFilesExporter())

    @MainActor static var current: ExportDestinations {
        #if DEBUG
        if FakeExportDestinations.isEnabled { return FakeExportDestinations.shared.destinations }
        #endif
        return live
    }
}

/// Why a save to Photos did not happen.
enum PhotosSaveOutcome: Equatable, Sendable {
    case saved
    /// Add-only access is off (denied or restricted); nothing was asked again and nothing was added.
    case notAllowed
    case failed
}

/// Saves to Photos through the add-only permission only: asks for it at the moment of need (the sheet explains it
/// first), never asks again once answered, and never asks for read access, which `Permission` cannot even name.
enum PhotosExport {
    static func save(_ files: [URL], center: any PermissionsCenter, photos: any PhotosVideoSaving) async throws -> PhotosSaveOutcome {
        var state = await center.status(of: .photosAdd)
        if state == .notDetermined { state = await center.request(.photosAdd) }
        guard state == .authorized else { return .notAllowed }
        try Task.checkCancellation()
        do {
            try await photos.addVideos(files)
            return .saved
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return .failed
        }
    }
}

/// The photo library through PhotoKit's creation request, which add-only access allows. The file is copied in, so
/// JOVRA's own copy stays where it is.
struct LivePhotosLibrary: PhotosVideoSaving {
    func addVideos(_ files: [URL]) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            for file in files {
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = false
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: file, options: options)
            }
        }
    }
}

/// The system's export sheet for Files (`UIDocumentPickerViewController(forExporting:asCopy:)`), presented over
/// whatever JOVRA shows on top. Copies, never moves.
@MainActor final class LiveFilesExporter: NSObject, FilesExporting, UIDocumentPickerDelegate {
    private var pending: CheckedContinuation<FilesExportOutcome, Never>?

    func export(_ files: [URL]) async -> FilesExportOutcome {
        guard pending == nil, let top = Self.topViewController() else { return .unavailable }
        let picker = UIDocumentPickerViewController(forExporting: files, asCopy: true)
        picker.delegate = self
        return await withCheckedContinuation { continuation in
            pending = continuation
            top.present(picker, animated: true)
        }
    }

    nonisolated func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        MainActor.assumeIsolated { finish(.saved) }
    }

    nonisolated func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        MainActor.assumeIsolated { finish(.cancelled) }
    }

    private func finish(_ outcome: FilesExportOutcome) {
        pending?.resume(returning: outcome)
        pending = nil
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }
}
