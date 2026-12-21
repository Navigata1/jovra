import AVFoundation
import JovraCore
import JovraMedia
import SwiftUI

/// The capture route's container (T17). It owns the coordinator, derives `CaptureRoutePhase` and shows the
/// phase's view; framing, scoring and court mode are slots other tickets fill without editing this file.
/// Without a setup it opens with a default singles draft. Calibration, live scoring and hardware
/// endurance remain separate acceptance gates; no court check, score or stat is fabricated.
struct CaptureScreen: View {
    nonisolated static let isPlaceholder = false
    var setup: SessionSetupDraft?
    @Environment(AppRouter.self) private var router
    @Environment(\.localCaptureLibrary) private var library
    @Environment(\.permissionsCenter) private var permissions
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.captureConfig) private var config
    @State private var choices: CaptureSetupChoices
    @State private var coordinator: NativeCaptureCoordinator?
    @State private var cameraExplanation = false
    /// Set once JOVRA's camera explanation has been shown here, so closing it shows the card, not the sheet again.
    @State private var cameraExplained = false
    /// Why the camera cannot record (W2-06): the card that replaces "Preparing your recording".
    @State private var cameraBlock: CaptureCameraBlock?
    @State private var microphoneExplanation = false
    /// The player's answer to the microphone explanation, once given (or the sheet closed).
    @State private var microphoneAnswer: PermissionState?
    @State private var sheet: CaptureSheet?
    @State private var closeAfterSave = false
    /// The player chose Stop and save on the held-navigation sheet: once saved, what was held opens.
    @State private var leaveAfterSave = false
    @State private var failed = false
    @State private var toasts = ToastCenter(announcer: PoliteAnnouncer())
    @State private var keepAwake = CaptureKeepAwake()

    init(setup: SessionSetupDraft?) {
        self.setup = setup
        _choices = State(initialValue: setup?.captureChoices ?? .defaultSinglesDraft)
    }

    private var phase: CaptureRoutePhase {
        CaptureRoutePhase(enginePhase: coordinator?.status?.phase, isSaved: coordinator?.savedRecording != nil)
    }

    /// A recording is running or paused (or between the two): leaving now would abandon it, so the router
    /// holds every other destination until the player stops and saves or keeps recording (W2-06).
    private var isRecordingLive: Bool {
        guard let coordinator, coordinator.sessionID != nil, coordinator.savedRecording == nil, !coordinator.isDeleted else { return false }
        switch coordinator.status?.phase {
        case .recording?, .pausing?, .paused?, .stopping?: return true
        default: return false
        }
    }

    /// A setup from S04 is recorded exactly or not at all: no other mode or format is substituted.
    private var support: SessionSetupDraft.CaptureSupport { setup?.captureSupport ?? .supported }
    private var isSupported: Bool { support == .supported }

    /// Set once the engine has stopped with nothing saved: the recording phase then shows what failed.
    private var stopFailure: CaptureStopFailure? {
        guard let coordinator, let status = coordinator.status, coordinator.savedRecording == nil else { return nil }
        return CaptureRecordingState(status).stopFailure(isWorking: coordinator.isSettling, recorded: coordinator.stopFailure)
    }

    var body: some View {
        Group {
            if phase == .recording, isSupported, let coordinator, let status = coordinator.status {
                recordingPhase(coordinator, status: status)
            } else {
                column
            }
        }
        .background(Color.jovra(.background).ignoresSafeArea())
        .preferredColorScheme(.dark)
        .overlay(alignment: .top) { if sheet == nil { toast } }
        .interactiveDismissDisabled(phase == .recording)
        .task { if choices.isValid { await prepare() } }
        // However the explanation ends (allowed, refused, Not now or swiped away), the camera is checked
        // again: recording, or the card that says why it can't (W2-06).
        .sheet(isPresented: $cameraExplanation, onDismiss: { Task { await prepare() } }) {
            PermissionExplanationSheet(permission: .camera)
        }
        .sheet(isPresented: $microphoneExplanation, onDismiss: {
            if microphoneAnswer == nil { microphoneAnswer = .notDetermined }
            Task { await prepare() }
        }) {
            PermissionExplanationSheet(permission: .microphone) { microphoneAnswer = $0 }
        }
        .sheet(item: $sheet, onDismiss: sheetDismissed) { presented in sheetContent(presented) }
        .onChange(of: coordinator?.status?.phase) { _, phase in keepAwake.update(for: scenePhase == .active ? phase : nil) }
        .onChange(of: coordinator?.status?.interruption) { _, interruption in
            guard let interruption else { if sheet == .interruption { sheet = nil }; return }
            interrupted(interruption)
        }
        .onChange(of: coordinator?.savedRecording) { _, saved in
            guard let saved else { return }
            PoliteAnnouncer().announce(CaptureRecordingCopy.stopAnnouncement(saved))
        }
        .onChange(of: isRecordingLive, initial: true) { _, isLive in
            router.setRecordingLive(isLive)
            // The recording ended without the player's Stop and save (the engine's own stop): nothing to hold.
            if !isLive, !leaveAfterSave, !router.heldDestinations.isEmpty {
                router.dropHeldDestinations()
                if sheet == .heldNavigation { sheet = nil }
            }
        }
        .onChange(of: router.heldDestinations.count) { _, count in
            if count > 0, isRecordingLive, sheet == nil { sheet = .heldNavigation }
        }
        .onChange(of: stopFailure) { _, failure in
            if let failure { toasts.dismiss(); PoliteAnnouncer().announce(CaptureRecordingCopy.stopFailureAnnouncement(failure)) }
        }
        // Battery, storage and heat are read again for as long as the recording phase is up; the task
        // ends with the phase. The engine's own stop at low storage or battery lands like the player's.
        .task(id: phase) {
            if phase == .recording { await coordinator?.keepBudgetCurrent() }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase != .active { keepAwake.release() } else { keepAwake.update(for: coordinator?.status?.phase) }
            // Back from iOS Settings: the camera may be allowed now.
            if newPhase == .active, cameraBlock != nil { Task { await prepare() } }
            if newPhase == .background, coordinator?.status?.phase == .recording, coordinator?.isWorking == false {
                perform { try await coordinator?.interrupt(reason: .backgrounded) }
            }
        }
        .onDisappear {
            keepAwake.release()
            router.dropHeldDestinations()
            router.setRecordingLive(false)
            Task { try? await coordinator?.leaveScreen() }
        }
    }

    // MARK: Phases

    private var column: some View {
        VStack(spacing: 0) {
            HStack {
                CloseControl(label: String(localized: "Close capture", table: "Capture"), identifier: "capture.close") { close() }
                Spacer()
                JovraLockup(height: 28)
            }.padding(Space.x2)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x2) {
                    Text(AppDestination.fullScreen(.capture(setup)).info.title)
                        .jovraDisplayTitle().accessibilityAddTraits(.isHeader).accessibilityIdentifier("screen.title")
                    Text((setup?.kind ?? .singlesMatch).title).font(.jovraHeadline).foregroundStyle(.jovra(.textPrimary))
                        .accessibilityIdentifier("capture.kind")
                    columnContent
                }.padding(.horizontal, Space.screenMargin).padding(.bottom, Space.x3)
                    .frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity)
            }.clipped().scrollDismissesKeyboard(.interactively)
        }
    }

    @ViewBuilder private var columnContent: some View {
        if support == .modeUnavailable {
            StateCard(symbol: "video.slash", title: String(localized: "This recording mode is not available yet", table: "Capture"),
                      message: String(localized: "Close this screen to keep your selected mode. It will not be replaced with a singles match.", table: "Capture"))
        } else if support == .formatUnavailable {
            StateCard(symbol: "video.slash", title: SetupCopy.formatNotRecordableTitle,
                      message: SetupCopy.formatNotRecordableMessage)
                .accessibilityIdentifier("capture.formatUnavailable")
        } else if case .unavailable = library {
            StateCard(symbol: "externaldrive.badge.exclamationmark", title: String(localized: "Local library unavailable", table: "Capture"),
                      message: String(localized: "Close JOVRA and try again. Your existing videos are not removed.", table: "Capture"))
        } else if coordinator == nil, let cameraBlock {
            CaptureCameraAccessCard(block: cameraBlock, allowCamera: { cameraExplanation = true },
                                    importVideo: { router.show(.push(.sessions(.importVideos))) })
        } else if let coordinator, let saved = coordinator.savedRecording {
            CaptureSavedPhase(recording: saved, isFixture: coordinator.isFixture,
                              seeProcessing: coordinator.sessionID.map { session in { router.present(.processing(session)) } },
                              openLibrary: { router.show(.tab(.sessions)) }, done: { router.dismissFullScreen() })
        } else if let coordinator {
            CaptureFramingPhase(coordinator: coordinator, choices: choices, fixture: fixtureURL,
                                editDetails: { sheet = .editDetails },
                                start: { perform { try await coordinator.start() } })
        } else {
            CaptureSetupFields(choices: $choices)
            Button(String(localized: "Frame your court", table: "Capture")) { Task { await prepare() } }
                .buttonStyle(.jovraPrimary).disabled(!choices.isValid).accessibilityIdentifier("capture.prepare")
            if coordinator == nil, choices.isValid, !failed {
                ProgressView(String(localized: "Preparing your recording", table: "Capture"))
                    .tint(.jovra(.textPrimary)).foregroundStyle(.jovra(.textPrimary))
            }
        }
        if failed, coordinator?.savedRecording == nil {
            StateCard(symbol: "exclamationmark.triangle", title: String(localized: "Recording unavailable", table: "Capture"),
                      message: String(localized: "Your existing footage stays on this iPhone. Close this screen and try again.", table: "Capture"))
        }
    }

    private func recordingPhase(_ coordinator: NativeCaptureCoordinator, status: CaptureStatus) -> some View {
        var simulate: (() -> Void)?
        #if DEBUG
        if coordinator.isFixture { simulate = { perform { try await coordinator.interrupt(reason: .interruption) } } }
        #endif
        return CaptureRecordingPhase(
            state: CaptureRecordingState(status), previewConnection: coordinator.previewConnection,
            previewSession: coordinator.previewSession,
            fixture: coordinator.isFixture ? fixtureURL : nil, isFixture: coordinator.isFixture,
            batteryFraction: coordinator.batteryFraction, previewMode: status.previewMode,
            isWorking: coordinator.isWorking, failed: failed, stopFailure: stopFailure,
            competitionMode: config.competitionMode, isObscured: sheet != nil,
            actions: .init(markPoint: { markPoint(coordinator) },
                           pause: { perform { try await coordinator.pause() } },
                           resume: { perform { try await coordinator.resume() } },
                           stop: { sheet = .stopConfirmation },
                           delete: { sheet = .deleteConfirmation },
                           retryDelete: { delete() },
                           close: { router.dismissFullScreen() },
                           simulateInterruption: simulate))
    }

    // MARK: Sheets

    @ViewBuilder private func sheetContent(_ presented: CaptureSheet) -> some View {
        switch presented {
        case .stopConfirmation:
            CaptureDecisionSheet(
                symbol: "stop.circle", title: String(localized: "Stop recording?", table: "Capture"),
                message: String(localized: "JOVRA will try to save the recording on this iPhone.", table: "Capture"),
                primary: .init(title: String(localized: "Stop and save", table: "Capture"), identifier: "capture.confirmStop") {
                    sheet = nil; stop()
                },
                secondary: .init(title: String(localized: "Keep recording", table: "Capture"), identifier: "capture.keepRecording") {
                    closeAfterSave = false; sheet = nil
                },
                identifier: "capture.stopSheet")
        case .deleteConfirmation:
            CaptureDecisionSheet(
                symbol: "trash", title: String(localized: "Delete this recording?", table: "Capture"),
                message: String(localized: "Everything recorded in this session is removed from this iPhone. This cannot be undone.", table: "Capture"),
                primary: .init(title: String(localized: "Delete recording", table: "Capture"), identifier: "capture.confirmDelete",
                               isDestructive: true) { sheet = nil; delete() },
                secondary: .init(title: String(localized: "Keep recording", table: "Capture"), identifier: "capture.keepRecording") { sheet = nil },
                identifier: "capture.deleteSheet")
        case .interruption:
            if let interruption = coordinator?.status?.interruption {
                let feedback = feedback(for: interruption)
                CaptureDecisionSheet(
                    symbol: "pause.circle", title: CaptureRecordingCopy.interruptionTitle(interruption),
                    message: feedback.message,
                    primary: .init(title: String(localized: "Resume recording", table: "Capture"), identifier: "capture.interruption.resume") {
                        sheet = nil; perform { try await coordinator?.resume() }
                    },
                    secondary: .init(title: String(localized: "Finish session", table: "Capture"), identifier: "capture.interruption.finish") {
                        sheet = nil; stop()
                    },
                    identifier: "capture.interruptionSheet") {
                    if let confirmation = feedback.confirmation {
                        StatusPill(text: confirmation, tone: .positive)
                            .accessibilityIdentifier("capture.segmentSaved")
                    }
                    CaptureGapList(gaps: coordinator?.status?.gaps ?? [], ink: .textSecondary)
                }
            }
        case .heldNavigation:
            CaptureDecisionSheet(
                symbol: "record.circle", title: String(localized: "Finish this recording first?", table: "Capture"),
                message: String(localized: "JOVRA was asked to open another screen. Stop and save this recording to go there, or keep recording.", table: "Capture"),
                primary: .init(title: String(localized: "Stop and save", table: "Capture"), identifier: "capture.held.stopAndSave") {
                    leaveAfterSave = true; sheet = nil; stop()
                },
                secondary: .init(title: String(localized: "Keep recording", table: "Capture"), identifier: "capture.held.keepRecording") {
                    router.dropHeldDestinations(); sheet = nil
                },
                identifier: "capture.heldSheet")
        case .editDetails:
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.x2) {
                        Text("Edit match details", tableName: "Capture")
                            .font(.title2.weight(.bold)).foregroundStyle(.jovra(.textPrimary))
                            .accessibilityAddTraits(.isHeader)
                        CaptureSetupFields(choices: $choices)
                    }
                    .padding(Space.screenMargin)
                }
                .scrollDismissesKeyboard(.interactively)
                Button(String(localized: "Done", table: "Capture")) { sheet = nil }
                    .buttonStyle(.jovraPrimary).disabled(!choices.isValid)
                    .accessibilityIdentifier("capture.details.done")
                    .padding(.horizontal, Space.screenMargin)
                    .padding(.vertical, Space.x1)
            }
            .background(Color.jovra(.background).ignoresSafeArea())
            .presentationDetents([.large])
            .interactiveDismissDisabled()
        }
    }

    private func sheetDismissed() {
        if choices.isValid { try? coordinator?.updateSeed(choices.seed) }
        // A destination held while another question was open is asked about once that one is answered.
        if sheet == nil, !leaveAfterSave, isRecordingLive, !router.heldDestinations.isEmpty { sheet = .heldNavigation }
    }

    // MARK: Actions

    @ViewBuilder private var toast: some View {
        if let message = toasts.current {
            ToastView(message: message, undo: toasts.undo, dismiss: toasts.dismiss)
                .padding(.horizontal, Space.screenMargin)
                .padding(.top, 64)
                .frame(maxWidth: ReadableColumn.maximumWidth)
                .transition(.opacity)
                .id(message.id)
        }
    }

    private var fixtureURL: URL? { Bundle.main.url(forResource: "fixture-camera-720p30", withExtension: "mp4") }

    private func prepare() async {
        guard choices.isValid, coordinator == nil, isSupported, case .ready(let library) = library else { return }
        guard await cameraAllowsRecording() else { return }
        #if targetEnvironment(simulator)
        guard let fixtureURL else { failed = true; return }
        let clock = RealtimeCaptureClock()
        let source: any CaptureSource = FixtureCamera(url: fixtureURL, clock: clock)
        #else
        let clock = RealtimeCaptureClock()
        let source: any CaptureSource = CameraSource()
        #endif
        guard let microphone = await microphoneChoice() else { return }
        // The preset and microphone chosen on S04, so its camera row and storage estimate are what is recorded.
        let preset = CaptureRecordingPlan.preset(for: setup?.sessionSetup, offered: setup?.sessionSetup == nil ? [] : await CameraFormatSource.load())
        guard coordinator == nil else { return }
        let candidate = NativeCaptureCoordinator(library: library, source: source, clock: clock)
        coordinator = candidate
        do { try await candidate.prepare(seed: choices.seed, preset: preset, microphone: microphone) }
        catch { failed = true }
    }

    /// Whether the camera lets this screen record now; otherwise shows JOVRA's explanation or the card.
    /// The microphone plays no part: recording never waits on it (CLAUDE.md rule 3).
    private func cameraAllowsRecording() async -> Bool {
        #if targetEnvironment(simulator)
        let usesFixture = true
        #else
        let usesFixture = false
        #endif
        let state = await permissions.status(of: .camera)
        switch CaptureCameraGate(camera: state, explained: cameraExplained, usesFixture: usesFixture) {
        case .record:
            cameraBlock = nil
            return true
        case .explain:
            cameraExplained = true
            cameraExplanation = true
            return false
        case .blocked(let block):
            cameraBlock = block
            return false
        }
    }

    /// The microphone state to record with, or nil while the explanation is shown. Once the player has
    /// answered (or closed it) recording goes ahead either way. The simulator's fixture never asks.
    private func microphoneChoice() async -> SessionRecordingMicrophone? {
        let on = setup?.sessionSetup?.microphoneOn ?? false
        let state: PermissionState
        if let microphoneAnswer { state = microphoneAnswer } else { state = await permissions.status(of: .microphone) }
        switch CaptureRecordingPlan.microphone(on: on, permission: state) {
        case .record(let microphone): return microphone
        case .askFirst:
            #if targetEnvironment(simulator)
            return .notRequested
            #else
            if microphoneAnswer != nil { return .notRequested }
            microphoneExplanation = true
            return nil
            #endif
        }
    }

    private func markPoint(_ coordinator: NativeCaptureCoordinator) {
        do {
            let at = try EngineMarkPointAction(coordinator: coordinator).markPoint()
            toasts.show(String(localized: "Point marked · \(CaptureRecordingCopy.clock(at))", table: "Capture"))
        } catch { failed = true }
    }

    private func feedback(for interruption: CaptureInterruption) -> CaptureRecordingCopy.InterruptionFeedback {
        let state = coordinator?.status.map { CaptureRecordingState($0) }
        return CaptureRecordingCopy.feedback(interruption, savedThroughMs: state?.savedThroughMs,
                                             hasGaps: state?.gaps.isEmpty != true)
    }

    private func interrupted(_ interruption: CaptureInterruption) {
        toasts.dismiss()
        PoliteAnnouncer().announce(feedback(for: interruption).announcement)
        if sheet == nil { sheet = .interruption }
    }

    private func stop() {
        perform {
            do { try await coordinator?.stop() } catch {
                // Not saved: the stopped state says what is still on this iPhone, so nothing held opens over it.
                if leaveAfterSave { leaveAfterSave = false; router.dropHeldDestinations() }
                throw error
            }
            if closeAfterSave { router.dismissFullScreen() }
            else if leaveAfterSave { leaveAfterSave = false; router.releaseHeldDestinations() }
        }
    }

    private func delete() {
        guard let coordinator, let id = coordinator.sessionID else { return }
        perform {
            try await coordinator.deleteRecording()
            PoliteAnnouncer().announce(CaptureRecordingCopy.deletedAnnouncement)
            config.onConsentWithdrawn?(id)
            router.dismissFullScreen()
        }
    }

    private func perform(_ action: @escaping () async throws -> Void) {
        Task { do { try await action() } catch { failed = true } }
    }

    private func close() {
        if coordinator?.status?.phase == .recording || coordinator?.status?.phase == .paused {
            closeAfterSave = true; sheet = .stopConfirmation
        } else { router.dismissFullScreen() }
    }
}
