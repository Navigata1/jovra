import Foundation
import JovraCore
import JovraMedia
import Network
import UIKit

extension CaptureActivity {
    /// The app's one capture activity signal: every capture engine reports through it and the processing
    /// scheduler reads it, so no stage starts while a recording is in progress.
    static let app = CaptureActivity()
}

/// Registration is owned by the main-actor monitor. These cancellation APIs are
/// thread-safe, including when the last reference is released off the main actor.
private final class ProcessingSubscriptions {
    var notifications: [NSObjectProtocol] = []
    var capture: UUID?
    let path = NWPathMonitor()

    deinit {
        path.cancel()
        if let capture { CaptureActivity.app.removeObserver(capture) }
        for token in notifications { NotificationCenter.default.removeObserver(token) }
    }
}

/// Reads what the processing queue needs to know about the device (capture activity, heat, power,
/// Low Power Mode, the archive and Wi-Fi) and reports every change on the main actor.
@MainActor
final class ProcessingConditionsMonitor {
    private(set) var conditions: ProcessingConditions
    var onChange: (@MainActor (ProcessingConditions) -> Void)?
    /// Called when the app moves to the background (true) or returns (false).
    var onBackground: (@MainActor (Bool) -> Void)?

    private let archiveState: LaunchConfiguration.ArchiveState?
    private let injectedDevice: LaunchConfiguration.ProcessingDevice?
    private var onWiFi = false
    private let subscriptions = ProcessingSubscriptions()
    /// The path monitor's queue name (an identifier, never shown).
    private static let pathQueueName = "com.islanddevcrew.jovra.processing.path"

    init(launch: LaunchConfiguration) {
        archiveState = launch.archiveState
        #if DEBUG
        injectedDevice = launch.processingDevice
        #else
        injectedDevice = nil
        #endif
        conditions = ProcessingConditions(captureActive: CaptureActivity.app.isActive, thermal: .nominal,
                                          externalPower: false, lowPowerMode: false, backup: .awaitingSetup)
    }

    func start() {
        guard subscriptions.notifications.isEmpty else { return }
        UIDevice.current.isBatteryMonitoringEnabled = true
        let center = NotificationCenter.default
        for name in [ProcessInfo.thermalStateDidChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange,
                     UIDevice.batteryStateDidChangeNotification] {
            subscriptions.notifications.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        subscriptions.notifications.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onBackground?(true) }
        })
        subscriptions.notifications.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onBackground?(false) }
        })
        subscriptions.capture = CaptureActivity.app.observe { [weak self] _ in
            Task { @MainActor [weak self] in self?.refresh() }
        }
        subscriptions.path.pathUpdateHandler = { [weak self] update in
            let wifi = update.status == .satisfied && update.usesInterfaceType(.wifi)
            Task { @MainActor [weak self] in
                self?.onWiFi = wifi
                self?.refresh()
            }
        }
        subscriptions.path.start(queue: DispatchQueue(label: Self.pathQueueName))
        refresh()
    }

    /// Whether JOVRA is in the background now (true when the system launched it for the overnight task).
    var isInBackground: Bool { UIApplication.shared.applicationState == .background }

    func refresh() {
        let battery = UIDevice.current.batteryState
        let next = Self.applying(injectedDevice, to: ProcessingConditions(
            captureActive: CaptureActivity.app.isActive,
            thermal: Self.thermal(ProcessInfo.processInfo.thermalState),
            externalPower: battery == .charging || battery == .full,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            backup: backupReadiness
        ))
        guard next != conditions else { return }
        conditions = next
        onChange?(next)
    }

    /// Only a connected archive can take a backup, and only on Wi-Fi (the v1 default). Until the archive
    /// service exists every backup waits for setup.
    private var backupReadiness: ProcessingConditions.BackupReadiness {
        guard archiveState == .connected else { return .awaitingSetup }
        return onWiFi ? .ready : .waitingForWiFi
    }

    /// A UI test's injected device state (`-processingDevice`) over what the device reports.
    private static func applying(_ device: LaunchConfiguration.ProcessingDevice?,
                                 to conditions: ProcessingConditions) -> ProcessingConditions {
        var result = conditions
        switch device {
        case .lowPowerOnBattery?:
            result.lowPowerMode = true
            result.externalPower = false
        case .tooWarm?:
            result.thermal = .serious
        case nil:
            break
        }
        return result
    }

    private static func thermal(_ state: ProcessInfo.ThermalState) -> ProcessingConditions.Thermal {
        switch state {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        @unknown default: .critical
        }
    }
}
