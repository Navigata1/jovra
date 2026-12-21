import Foundation
import Observation
import OSLog
import SwiftUI

/// The five main tabs, in display order.
enum AppTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case home, sessions, record, insights, profile

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: String(localized: "Home", table: "App")
        case .sessions: String(localized: "Sessions", table: "App")
        case .record: String(localized: "Record", table: "App")
        case .insights: String(localized: "Insights", table: "App")
        case .profile: String(localized: "Profile", table: "App")
        }
    }

    var symbol: String {
        switch self {
        case .home: "house"
        case .sessions: "calendar"
        case .record: "plus"
        case .insights: "chart.bar"
        case .profile: "person"
        }
    }

    /// Filled variant for the selected tab (only where SF Symbols has one; `calendar` has no fill).
    var selectedSymbol: String {
        switch self {
        case .home: "house.fill"
        case .sessions: "calendar"
        case .record: "plus"
        case .insights: "chart.bar.fill"
        case .profile: "person.fill"
        }
    }

    /// Stable identifier for UI tests.
    var accessibilityIdentifier: String { "tab.\(rawValue)" }
}

/// Everything about where the player is, as one value: what state restoration saves and restores.
struct RouterState: Codable, Equatable, Sendable {
    /// The pre-shell route while welcome or onboarding is up; nil once the shell shows.
    var preShell: PreShellRoute?
    var selectedTab: AppTab = .home
    var sessionsPath: [SessionsRoute] = []
    var insightsPath: [InsightsRoute] = []
    var profilePath: [ProfileRoute] = []
    var fullScreen: FullScreenRoute?
    var sheet: SheetRoute?

    /// The bytes kept in scene storage.
    func restorationData() throws -> Data {
        try JSONEncoder().encode(self)
    }

    init() {}

    /// This state without the destinations `availability` does not allow: a tab it hides falls back to
    /// Home, a stack ends before its first unavailable screen, and an unavailable cover or sheet is closed.
    func keeping(_ availability: RouteAvailability) -> RouterState {
        var kept = self
        if !availability.allows(.tab(selectedTab)) { kept.selectedTab = .home }
        kept.sessionsPath = Array(sessionsPath.prefix { availability.allows(.push(.sessions($0))) })
        kept.insightsPath = Array(insightsPath.prefix { availability.allows(.push(.insights($0))) })
        kept.profilePath = Array(profilePath.prefix { availability.allows(.push(.profile($0))) })
        if let fullScreen, !availability.allows(.fullScreen(fullScreen)) { kept.fullScreen = nil; kept.sheet = nil }
        if let sheet, !availability.allows(.sheet(sheet)) { kept.sheet = nil }
        return kept
    }

    /// Decodes saved state. Data from an older build that no longer decodes throws; the caller then
    /// starts fresh rather than restoring half a state.
    init(restorationData data: Data) throws {
        self = try JSONDecoder().decode(RouterState.self, from: data)
    }
}

/// App-wide navigation state, provided through the SwiftUI environment. Feature code calls
/// `show(_:)`, `present(_:)` and friends; it never builds views for another feature.
@MainActor
@Observable
final class AppRouter {
    var state: RouterState
    /// What this build lets the player reach (W1-03). Release refuses placeholders; Debug allows them.
    let availability: RouteAvailability
    /// True while the capture route has a recording running or paused (W2-06). Nothing takes the player
    /// away from it then: every destination asked for is held, never opened over the recording.
    private(set) var isRecordingLive = false
    /// What was asked for while the recording was live, in order. The capture route asks the player to stop
    /// and save (which opens these) or keep recording (which drops them).
    private(set) var heldDestinations: [AppDestination] = []

    /// Restored state keeps only what `availability` allows: a saved route to a screen this build hides
    /// (or one an older build could show) is dropped rather than opened.
    init(state: RouterState = RouterState(), availability: RouteAvailability = .build) {
        self.availability = availability
        self.state = state.keeping(availability)
    }

    convenience init(selectedTab: AppTab, availability: RouteAvailability = .build) {
        var state = RouterState()
        state.selectedTab = selectedTab
        self.init(state: state, availability: availability)
    }

    // MARK: Reading

    var selectedTab: AppTab { state.selectedTab }
    var fullScreenRoute: FullScreenRoute? { state.fullScreen }
    var sheet: SheetRoute? { state.sheet }
    var preShell: PreShellRoute? { state.preShell }

    /// The tab bar shows only in the shell, with no full-screen route up.
    var isTabBarVisible: Bool { state.preShell == nil && state.fullScreen == nil }

    // MARK: Navigating

    func select(_ tab: AppTab) {
        guard admits(.tab(tab)), !holds(.tab(tab)) else { return }
        state.selectedTab = tab
    }

    /// Presents a full-screen route over the current tab, which is kept for when it is dismissed.
    func present(_ route: FullScreenRoute) {
        guard admits(.fullScreen(route)), !holds(.fullScreen(route)) else { return }
        state.sheet = nil
        state.fullScreen = route
    }

    /// Dismisses the full-screen route and any sheet presented over it. Closing capture ends its protection:
    /// the route's own leaving stops and saves a live recording (`NativeCaptureCoordinator.leaveScreen`).
    func dismissFullScreen() {
        isRecordingLive = false
        heldDestinations = []
        state.sheet = nil
        state.fullScreen = nil
    }

    /// Presents a sheet over whatever is showing (a tab, a push or a full-screen route).
    func present(sheet: SheetRoute) {
        guard admits(.sheet(sheet)), !holds(.sheet(sheet)) else { return }
        state.sheet = sheet
    }

    func dismissSheet() { state.sheet = nil }

    /// Pushes onto the stack of the route's tab, selecting that tab.
    func push(_ route: PushRoute) {
        guard admits(.push(route)), !holds(.push(route)) else { return }
        state.selectedTab = route.tab
        switch route {
        case .sessions(let route): state.sessionsPath.append(route)
        case .insights(let route): state.insightsPath.append(route)
        case .profile(let route): state.profilePath.append(route)
        }
    }

    /// Leaves welcome and onboarding for the shell.
    func enterShell() { state.preShell = nil }

    /// Sends the app to `destination` from anywhere: what deep links and the launch harness use.
    /// A push replaces its tab's stack, so the destination is one Back away from the tab root.
    func show(_ destination: AppDestination) {
        guard admits(destination), !holds(destination) else { return }
        switch destination {
        case .preShell(let route):
            state = RouterState()
            state.preShell = route
        case .tab(let tab):
            leaveFocusedFlows()
            state.selectedTab = tab
        case .push(let route):
            leaveFocusedFlows()
            switch route {
            case .sessions(let route): state.sessionsPath = [route]
            case .insights(let route): state.insightsPath = [route]
            case .profile(let route): state.profilePath = [route]
            }
            state.selectedTab = route.tab
        case .fullScreen(let route):
            state.preShell = nil
            present(route)
        case .sheet(let route):
            state.preShell = nil
            present(sheet: route)
        }
    }

    /// Applies several destinations in order (a deep link may select a tab, then present a route).
    func show(_ destinations: [AppDestination]) {
        destinations.forEach(show)
    }

    /// Whether `destination` may open; a refusal is logged, never shown as a broken screen.
    private func admits(_ destination: AppDestination) -> Bool {
        guard availability.allows(destination) else {
            Logger(subsystem: "com.islanddevcrew.jovra", category: "Router")
                .notice("Refused unavailable route \(destination.info.launchName, privacy: .public)")
            return false
        }
        return true
    }

    // MARK: A live recording (W2-06)

    /// The capture route says whether its recording is running or paused. Ending it keeps what is held:
    /// the route decides whether to open it (`releaseHeldDestinations`) or drop it.
    func setRecordingLive(_ isLive: Bool) {
        isRecordingLive = isLive
    }

    /// After Stop and save: the recording is safe, so what was held opens, in the order it was asked for.
    func releaseHeldDestinations() {
        isRecordingLive = false
        let held = heldDestinations
        heldDestinations = []
        show(held)
    }

    /// Keep recording: what was held is dropped and the recording stays protected.
    func dropHeldDestinations() {
        heldDestinations = []
    }

    /// While the recording is live, `destination` is held instead of opened. True when it was held.
    private func holds(_ destination: AppDestination) -> Bool {
        guard isRecordingLive else { return false }
        heldDestinations.append(destination)
        Logger(subsystem: "com.islanddevcrew.jovra", category: "Router")
            .notice("Held \(destination.info.launchName, privacy: .public) while a recording is live")
        return true
    }

    private func leaveFocusedFlows() {
        state.preShell = nil
        state.fullScreen = nil
        state.sheet = nil
    }

    // MARK: Deep links

    /// Opens a `jovra://` link. Returns false (and changes nothing) for a link JOVRA does not know,
    /// including the Google Drive OAuth redirect, which belongs to the Drive sign-in session.
    @discardableResult
    func open(_ url: URL, sessions: any SessionLookup) async -> Bool {
        guard let link = DeepLink(url: url) else {
            Logger(subsystem: "com.islanddevcrew.jovra", category: "DeepLink")
                .notice("Ignored link with scheme \(url.scheme ?? "none", privacy: .public)")
            return false
        }
        guard link.isAvailable(in: availability) else {
            Logger(subsystem: "com.islanddevcrew.jovra", category: "DeepLink")
                .notice("Ignored a link to a screen this build does not offer")
            return false
        }
        show(await link.destinations(sessions: sessions))
        return true
    }
}
