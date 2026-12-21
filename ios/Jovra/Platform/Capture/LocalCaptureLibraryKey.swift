import JovraCore
import SwiftUI

enum LocalCaptureAvailability: Sendable {
    case ready(LocalCaptureLibrary)
    case unavailable
}

/// The app's single local actor is shared by capture, library and review. FixtureCamera writes visibly
/// marked sample sessions. A harness launch that asks for a library of its own gets a new one in a temporary
/// folder, so a UI test does not depend on the sessions earlier tests left in the app container and never
/// writes into the library saved on the device: `-library fresh` (empty), `-library facets` (the facet
/// fixtures), `-library library200` (200 Sample sessions, T62) and `-demo sample` (the shipped Sample library,
/// installed through SampleContent).
/// `-library relaunchable` starts an empty fixed temporary library; `-library relaunch` reopens it
/// unchanged for process-interruption tests.
/// In Debug, `-importStall` (a T26 UI-test seam) only pauses an import just before it publishes; on its own it keeps
/// the library saved on the device.
struct LocalCaptureLibraryKey: ServiceKey {
    static let defaultValue: LocalCaptureAvailability = resolve(.current)
    /// The fixed test library inside this app's temporary directory (V00).
    static let relaunchableFolder = "JOVRA-relaunchable"
    static func usesFake(_ configuration: LaunchConfiguration) -> Bool {
        #if DEBUG
        usesTemporaryLibrary(configuration) || configuration.importStall
        #else
        usesTemporaryLibrary(configuration)
        #endif
    }
    static func fake(for configuration: LaunchConfiguration) -> LocalCaptureAvailability {
        #if DEBUG
        let stall: (@Sendable (SessionWriteCheckpoint) throws -> Void)? = configuration.importStall ? stallBeforePublishing : nil
        #else
        let stall: (@Sendable (SessionWriteCheckpoint) throws -> Void)? = nil
        #endif
        guard usesTemporaryLibrary(configuration) else { return live(writeFault: stall) }
        let temporary = FileManager.default.temporaryDirectory
        switch configuration.library {
        case .relaunchable:
            let root = temporary.appendingPathComponent(relaunchableFolder, isDirectory: true)
            try? FileManager.default.removeItem(at: root)
            return open(root: root, writeFault: stall)
        case .relaunch:
            return open(root: temporary.appendingPathComponent(relaunchableFolder, isDirectory: true), writeFault: stall)
        case nil, .fresh, .facets, .library200:
            break
        }
        return open(root: temporary
            .appendingPathComponent("JOVRA-fresh-\(UUID().uuidString)", isDirectory: true),
                    seed: LibraryLaunchSeed.forLaunch(configuration), writeFault: stall)
    }
    private static func usesTemporaryLibrary(_ configuration: LaunchConfiguration) -> Bool {
        configuration.library != nil || configuration.demo == .sample
    }
    static func live() -> LocalCaptureAvailability { live(writeFault: nil) }

    #if DEBUG
    /// The staged copy and its document are on disk but unpublished: the state a crash must clean up.
    @Sendable private static func stallBeforePublishing(_ checkpoint: SessionWriteCheckpoint) throws {
        guard case .documentRenamed(let url) = checkpoint, url.pathComponents.contains(".files-imports") else { return }
        Thread.sleep(forTimeInterval: 600)
    }
    #endif

    private static func live(writeFault: (@Sendable (SessionWriteCheckpoint) throws -> Void)?) -> LocalCaptureAvailability {
        do {
            let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                    appropriateFor: nil, create: true)
                .appendingPathComponent("JOVRA", isDirectory: true)
            return open(root: root, writeFault: writeFault)
        } catch { return .unavailable }
    }

    private static func open(root: URL, seed: LibraryLaunchSeed? = nil,
                             writeFault: (@Sendable (SessionWriteCheckpoint) throws -> Void)? = nil) -> LocalCaptureAvailability {
        do { return .ready(try LocalCaptureLibrary(root: root, launchSeed: seed, writeFault: writeFault)) } catch { return .unavailable }
    }
}

extension EnvironmentValues {
    var localCaptureLibrary: LocalCaptureAvailability {
        get { self[LocalCaptureLibraryKey.self] }
        set { self[LocalCaptureLibraryKey.self] = newValue }
    }
}
