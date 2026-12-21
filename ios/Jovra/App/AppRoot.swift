import OSLog
import SwiftUI

/// The app's two roots: the pre-shell (welcome and onboarding) and the shell, swapped with a
/// cross-fade, or instantly with Reduce Motion (`PreShellMotion.rootSwap`). Owns the router, opens deep links, and saves and restores
/// the navigation state.
///
/// Where a launch starts, in order: the `-startRoute` the launch harness names; otherwise the state
/// restoration saved (only for a launch with no harness arguments, so a UI test always starts where
/// its arguments say); otherwise the welcome gate (`WelcomeGate`, T18) decides between pre-shell and
/// Home.
struct AppRoot: View {
    @State private var router: AppRouter
    /// The player profile (T18): read once here so the welcome gate can decide before the first frame.
    @State private var profile: PlayerProfileModel
    @State private var hasRestored = false
    /// Recordings adopted at this launch after JOVRA stopped while recording (T17's recovered-recording sheet).
    @State private var recoveredRecordings: [RecoveredCaptureReport] = []
    @State private var isShellSettled = false
    @State private var shellSettled: Task<Void, Never>?
    @SceneStorage("jovra.router.state") private var savedState: Data?
    /// Onboarding's answers in progress, saved beside the route so a restored onboarding step is never blank.
    @SceneStorage("jovra.onboarding.draft") private var savedDraft: Data?
    @Environment(\.localCaptureLibrary) private var captureLibrary
    @Environment(\.sessionLookup) private var sessions
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.launchConfiguration) private var launch
    @Environment(\.appleSignInClient) private var appleSignIn

    init() {
        let profile = PlayerProfileModel(availability: ProfileStoreKey.defaultValue)
        _profile = State(initialValue: profile)
        _router = State(initialValue: AppRoot.initialRouter(launch: .current, profile: profile.state))
    }

    var body: some View {
        ZStack {
            if let route = router.preShell {
                PreShellDestination(route: route)
                    .transition(rootSwap.transition)
            } else {
                AppShell()
                    .transition(rootSwap.transition)
            }
        }
        #if DEBUG
        .modifier(CoreComponentsGalleryHarness())
        .modifier(CourtGalleryHarness())
        #endif
        .animation(rootSwap.animation, value: router.preShell == nil)
        .environment(router)
        .environment(profile)
        .task { await profile.checkAppleCredential(using: appleSignIn) }
        .onOpenURL { url in
            Task { await router.open(url, sessions: sessions) }
        }
        .task {
            if case .ready(let library) = captureLibrary { recoveredRecordings = await library.reconcileAtStartup().reports }
        }
        .sheet(isPresented: Binding(get: { showsRecoveredRecordings }, set: { _ in })) {
            RecoveredRecordingSheet(reports: recoveredRecordings,
                                    openLibrary: { recoveredRecordings = []; router.show(.tab(.sessions)) },
                                    done: { recoveredRecordings = [] })
        }
        .onChange(of: isShellClear, initial: true) { _, isClear in
            shellSettled?.cancel()
            isShellSettled = false
            guard isClear else { return }
            shellSettled = Task {
                try? await Task.sleep(for: Self.presentationSettleTime)
                if !Task.isCancelled { isShellSettled = true }
            }
        }
        .onAppear(perform: restoreOnce)
        .onChange(of: router.state) { _, state in
            savedState = try? state.restorationData()
        }
        .onChange(of: profile.onboardingDraft) { _, draft in
            savedDraft = try? JSONEncoder().encode(draft)
        }
    }

    private var reduceMotion: Bool { systemReduceMotion || launch.reduceMotion }

    private var rootSwap: PreShellMotion { .rootSwap(reduceMotion: reduceMotion) }

    /// The recovered-recording sheet waits for the shell to be clear: a restored or harness-opened
    /// full-screen route (or another sheet) already owns the presentation, and two presentations at once
    /// would drop this one. The reports are kept until one of the sheet's two answers clears them.
    private var showsRecoveredRecordings: Bool { !recoveredRecordings.isEmpty && isShellClear && isShellSettled }

    private var isShellClear: Bool { router.preShell == nil && router.fullScreenRoute == nil && router.sheet == nil }

    /// Long enough for a closing full-screen route to finish leaving. Presented any sooner, the sheet
    /// would take on that route's forest appearance instead of the app's own.
    private static let presentationSettleTime = Duration.milliseconds(700)

    private func restoreOnce() {
        guard !hasRestored else { return }
        hasRestored = true
        guard Self.restoresSavedState(launch: .current), let savedState else { return }
        do {
            let restored = try RouterState(restorationData: savedState)
            // A saved route to a screen this build hides is dropped, never opened (W1-03).
            if let state = Self.restoration(of: restored, savedDraft: savedDraft, model: profile) {
                router.state = state.keeping(router.availability)
            }
        } catch {
            Logger(subsystem: "com.islanddevcrew.jovra", category: "Restoration")
                .notice("Saved navigation state did not decode; starting fresh. \(String(describing: error), privacy: .public)")
        }
    }

    /// What a restored navigation state becomes, or nil to keep where the launch already is.
    ///
    /// With no profile saved (a first run, or after "Delete all JOVRA data") a shell state never wins over the welcome
    /// gate. An onboarding step comes back only with the answers saved beside it (`OnboardingDraft`): without them a
    /// new player starts again on Welcome (where "Continue with Apple" is offered again if it is on), and a demo
    /// player's "Make it yours" starts again at its first step, so nobody resumes past fields that are now blank.
    static func restoration(of restored: RouterState, savedDraft: Data?, model: PlayerProfileModel) -> RouterState? {
        guard restored.preShell != nil || WelcomeGate.initialRoute(for: model.state) == nil else { return nil }
        guard case .onboarding = restored.preShell else { return restored }
        if let savedDraft, let draft = try? JSONDecoder().decode(OnboardingDraft.self, from: savedDraft) {
            model.resumeOnboarding(draft)
            return restored
        }
        var state = restored
        if model.needsWelcome {
            state.preShell = .welcome
        } else {
            model.beginOnboarding()
            state.preShell = .onboarding(step: 2)
        }
        return state
    }

    /// A launch with harness arguments starts where they say, never where a previous run left off.
    static func restoresSavedState(launch: LaunchConfiguration) -> Bool {
        launch == LaunchConfiguration()
    }

    static func initialRouter(launch: LaunchConfiguration, profile: PlayerProfileModel.State) -> AppRouter {
        let router = AppRouter()
        if let destination = launch.startDestination {
            router.show(destination)
        } else if let route = WelcomeGate.initialRoute(for: profile) {
            router.show(.preShell(route))
        }
        return router
    }
}
