import Foundation
import JovraCore

/// Which destinations this build lets the player reach (W1-03).
///
/// `RouteInfo.isPlaceholder` in the route catalog is the single source. A Debug build shows placeholders,
/// so development is unchanged and every route can be checked end to end. A Release build never shows a
/// screen that is still a placeholder: every entry point (tab, row, button, menu item, deep link) asks
/// `allows(_:)` and hides itself, and `AppRouter` refuses what is not allowed. When a ticket replaces its
/// placeholder it flips the catalog entry (`AppRouterTests` fails until it does), and its entry points
/// come back with no edit to the files that host them.
///
/// Two further rules come from what the app can honestly do today, not from the catalog:
/// - capture records singles matches in the formats `CaptureSetupChoices` scores, so a Release build
///   offers only those modes and formats (they come back when `SessionSetupDraft.captureSupport` grows);
/// - Drive-backed entries need a Google Drive client in the build (ADR-0008) as well as a real screen.
struct RouteAvailability: Equatable, Sendable {
    /// True in Debug builds: placeholder destinations stay reachable.
    var showsPlaceholders: Bool
    /// Whether this build carries a Google Drive client (`DriveClientConfiguration`).
    var isDriveConfigured: Bool

    /// The policy this build ships.
    static let build = RouteAvailability(showsPlaceholders: isDebugBuild,
                                         isDriveConfigured: DriveClientConfiguration.bundled.isConfigured)

    private static var isDebugBuild: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    /// Routes that open Google Drive features: hidden while the build has no Drive client.
    private static let driveLaunchNames: Set<String> = ["sheet.driveAccount", "sheet.restore", "profile.spaceSaver"]

    /// Whether the player may reach `destination` in this build.
    func allows(_ destination: AppDestination) -> Bool {
        if showsPlaceholders { return true }
        let info = destination.info
        if Self.isForcedVisible(info) { return true }
        guard !info.isPlaceholder else { return false }
        if Self.driveLaunchNames.contains(info.launchName), !isDriveConfigured { return false }
        if case .fullScreen(.capture(let setup?)) = destination {
            return setup.captureSupport == .supported
        }
        return true
    }

    /// The tabs the shell shows, in order.
    var tabs: [AppTab] {
        AppTab.allCases.filter { allows(.tab($0)) }
    }

    /// The session modes the Record tab offers: in Release, only the ones capture can record.
    var sessionModes: [SessionSetup.Mode] {
        SessionSetup.Mode.allCases.filter { mode in
            allows(.fullScreen(.capture(SessionSetupDraft(kind: SessionKind(mode)))))
        }
    }

    /// Whether the format sheet offers `choice`: in Release, only formats capture can score.
    func offers(_ choice: FormatChoice) -> Bool {
        guard !showsPlaceholders else { return true }
        return choice.preset.availability == .offered && choice.format.captureFormat != nil
    }

    /// Whether Processing shows its "Backing up" stage (there is nothing to back up to without Drive).
    var showsDriveBackup: Bool { showsPlaceholders || isDriveConfigured }

    /// The proof that the Release reachability test can fail: a build compiled with
    /// `JOVRA_RELEASE_GATE_PROOF` lets one placeholder through (scripts/ios/release-reachability-test.sh
    /// --prove-failure). No shipped build defines it.
    private static func isForcedVisible(_ info: RouteInfo) -> Bool {
        #if JOVRA_RELEASE_GATE_PROOF
        info.launchName == "profile.racketVault"
        #else
        false
        #endif
    }
}

extension AppRouter {
    /// Whether this router's build lets the player reach `destination`; entry points hide themselves when not.
    func allows(_ destination: AppDestination) -> Bool { availability.allows(destination) }
}
