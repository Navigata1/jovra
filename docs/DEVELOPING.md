# Developing JOVRA (iOS)

## Toolchain

| Tool | Version used for ticket #1 | Notes |
|---|---|---|
| Xcode | 26.6 (iOS 26.5 simulator SDK) | Deployment target is iOS 18.0 (ADR-0007). |
| Swift | 6.2+ (packages declare `swift-tools-version: 6.0`) | App target builds in Swift 6 language mode with complete concurrency checking. |
| XcodeGen | 2.46 | `brew install xcodegen` |
| Simulator | iPhone 17 Pro, iOS 26.5 (`83223876-0F7B-4B30-A051-AD9F08BD3C5E` on the build Mac) | Override with `SIMULATOR_ID=<udid>`. |

## Deployment target (ADR-0007)

The app targets **iOS 18.0**. iOS 26-only APIs sit behind `#available` checks with a stated iOS 18 fallback. The build
Mac has only the iOS 26.5 Simulator runtime, so **iOS 18 runtime behaviour is UNVERIFIED locally**: every simulator
run and CI job proves the iOS 26 code path only. Report each `#available` fallback as `unverified` until it has run on
an iOS 18 simulator or device.

## Layout (ADR-0005)

```
ios/
  project.yml                 XcodeGen spec (Jovra.xcodeproj is generated, never committed)
  Jovra/
    App/                      entry point, AppRoot (pre-shell / shell), AppShell (tabs), AppRouter, typed routes,
                              deep links, route catalog, placeholders, the ServiceKey seam, tab bar
    DesignSystem/
      Tokens/                 ColorRole (semantic light/dark/Increase Contrast colours), spacing, type,
                              Motion (nil under Reduce Motion) and the haptic set
      Components/             buttons, cards, stat tile, fraction popover, provenance/Sample/Fixture badges,
                              status pill, rows, state cards, banners, toasts, readable column, capability
                              detail; DEBUG gallery (`JOVRA_CORE_COMPONENT_GALLERY=<scenario>`) for UI tests
      Court/                  CourtDiagram, CourtMarker (+ legend), PerspectiveCourtGuide, CornerHandle and Loupe,
                              drawn from JovraCore CourtGeometry; DEBUG gallery (`JOVRA_COURT_GALLERY=<scenario>`)
      Art/                    vector hero and editorial art (no photographs, hidden from VoiceOver)
      Brand/                  BrandGeometry (Court Arc mark + JOVRA wordmark vectors), SwiftUI shapes, lockup
    Features/<Tab>/           one folder per feature (Home, Sessions, Record, Insights, Profile, Capture)
    Platform/LaunchConfiguration/  launch arguments (shared with the UI tests), Drive client configuration
    Platform/Permissions/     PermissionsCenter (live, fake, injected), guidance copy, the explanation sheet
    Platform/Preferences/     AppPreferences: every v1 preference key
    Platform/DataEraser/      the registry behind "Delete all JOVRA data"
    Resources/                Info.plist and Jovra.entitlements (both generated from project.yml),
                              Assets.xcassets, Localization/ (String Catalogs, JovraFormat)
  Config/                     Jovra.xcconfig (+ optional, git-ignored Drive.xcconfig)
  JovraTests/                 hosted unit tests (contrast, router, launch configuration, Drive config, formatting)
  JovraUITests/               XCUITest suites; Support/ holds the shared helpers, Harness/ the harness's own tests
  Packages/
    JovraCore/                Foundation-only domain layer; builds and tests on Linux (CI required check)
    JovraMedia/               AVFoundation/CoreMedia adapters over JovraCore; tested on macOS
    JovraVision/              on-device analysis pipeline: stages, checkpointing runner, suggestions (V track); macOS
```

ADR-0005 names the domain package "JovraKit" with two libraries. It is implemented as two sibling
packages (`JovraCore`, `JovraMedia`) so the Linux CI job can build JovraCore without ever resolving
a package that imports Apple frameworks.

Sources are globbed by folder: adding a file never needs a `project.yml` edit. Re-run
`scripts/ios/generate.sh` after adding or removing files.

## Commands

All scripts live in `scripts/ios/` and keep derived data in `.derivedData/` at the repo root.

| Command | What it does |
|---|---|
| `scripts/ios/generate.sh` | Generates `ios/Jovra.xcodeproj` from `ios/project.yml`. |
| `scripts/ios/test.sh` | `swift test` for JovraCore, JovraMedia and JovraVision, then `xcodebuild test` for `JovraTests` on the simulator (renders the media fixtures with `render.py --check` first); prints per-class counts and the `.xcresult` path. |
| `scripts/ios/ui-test.sh [-only-testing JovraUITests/<Class>[/<test>]]... [ticket]` | With `-only-testing` (repeatable), runs only those classes or tests, so a ticket shows exactly its own. Without it, runs all of `JovraUITests`, then a system-appearance pass with the simulator in light and in dark (restored afterwards). Prints per-class counts and the `.xcresult` path, and exports every named screenshot to `evidence/ios/<ticket>/` (default: branch name minus `ticket/` and the `t` before the number, so `ticket/t06-x` gives `06-x`). |
| `scripts/ios/release-reachability-test.sh [--prove-failure]` | Builds the app in the **Release** configuration and runs `JovraUITests/ReleaseReachabilityUITests`, which walks every reachable control (tabs, Home steps, Profile rows, Record sheets, Match overview, Replay and its ••• menu, deep links) and fails on any `placeholder.ticket` or `placeholder.comingLater`. The build sets `ENABLE_TESTABILITY=YES` (the scheme also builds `JovraTests`), as CI's Release step does, and `JOVRA_UI_TEST_HOOKS`, so the app parses the UI-test launch keys a shipped Release build ignores; `DEBUG` stays unset. `--prove-failure` builds with `JOVRA_RELEASE_GATE_PROOF` (the Racket Vault route forced visible) and exits 0 only if `scripts/ios/release-gate-proof-check.py` finds exactly one failure, at the walk's placeholder detector, with the other tests passing; a build failure, 0 tests or any other failure is not proof. In a Debug build the class skips itself. |
| `scripts/ios/check-build-config.sh` | Builds the app unsigned (no team) without and with a test Drive xcconfig; checks the entitlements in the binary (none: no Sign in with Apple, no HealthKit), every v1 Info.plist key and the absence of the HealthKit, JOVRA Room and Studio keys, that every URL type registers one valid (non-empty) scheme, the unconfigured (placeholder) and the configured Drive client, and that the unsigned build installs and runs. |
| `scripts/ios/side_by_side.py evidence/ios/<ticket>` | Pairs `sNN-*` screenshots with reference PNG NN and writes `side-by-side.html`; exits non-zero until every pair has a reviewer line in `reviews.txt`. |
| `scripts/ios/xcresult-summary.py <bundle.xcresult>` | Per-class passed/failed/skipped/expected-failure (XCTExpectFailure) counts, so every test case is counted; the device and the bundle path. |
| `scripts/l10n/check.sh` | The localization tools' tests, the literal-string lint, the copy lint and (with `BRANCH` and `BASE`) the String Catalog ownership check. CI job `l10n`. |
| `python3 scripts/media/render.py [--check] [--set NAME]` | Renders the media fixtures (frame counters, fixture camera, import set, harness clips, and T11's sample media and benchmark corpus) into `.cache/media/` and writes their ground truth; `--check` fails unless the committed ground truth and decoded-frame hashes are reproduced. Needs ffmpeg; a cold render of everything takes about 6 minutes. See `scripts/media/README.md`. `test.sh` runs `--check` first (it never rewrites committed truth). |
| `scripts/ios/sync-sample-library.sh [--check]` | Refreshes `ios/Jovra/Resources/SampleLibrary.bundle`, the app's byte-identical copy of the demo library (`spec/fixtures/sample/library`, the analysis overlays and the media manifest) that "Explore a demo" installs (T18). A `.bundle` folder is one resource, so its layout survives. `--check` changes nothing and names each difference; the hosted test `BundledSampleLibraryTests` fails on any. Run it after regenerating the sample fixtures. |
| `scripts/ios/bundle-sample-media.sh` | The Jovra target's build phase: copies the rendered sample media into the app (`SampleMedia/`), failing with the render command when it is missing. Set `JOVRA_SKIP_SAMPLE_MEDIA=YES` for a Debug build that does not need the demo video. |
| `swift run --package-path ios/Packages/JovraMedia jovra-benchmark run ...` | Runs a registered estimator through the benchmark harness and writes a benchmark record (`scripts/media/README.md`). |
| `python3 scripts/ci/check_privacy_manifest.py --app <Jovra.app>` | Fails unless the built app carries `PrivacyInfo.xcprivacy` (from `ios/Jovra/Resources/`) with no tracking, and every required-reason API (file timestamp, boot time, disk space, active keyboards, user defaults) found in the sources compiled into the app or in its binary has a declared category with a reason Apple allows. It also fails on a category declared without use. When code starts using one of these APIs, add the category and its reason to the manifest in the same change; the reasons are listed in the manifest's header comment. Its tests: `python3 -m unittest discover -s scripts/ci`. |
| `scripts/ios/render-app-icon.sh [proof.png]` | Re-renders `AppIcon-1024.png` from `BrandGeometry.swift` (and optionally a brand proof sheet). Run after changing the mark. |
| `scripts/ios/archive.sh [--output <dir>] [--build-number <n>]` | The App Store archive, export and validate pipeline (T63). Never uploads. See "Archive, export and validate" below. |
| `scripts/ios/perf-smoke.sh [--long \| --recording-minutes N] [--no-ui] [--json-out FILE]` | The T62 performance smoke: a Release build (testability on, coverage off, `JOVRA_UI_TEST_HOOKS` so the UI tests' launch keys are parsed) runs the performance tests (refold, replay seek, cold launch, the 200-session scroll; `--long` adds the 30-minute fixture-camera recording) and `perf-check.py` gates every metric against `ios/JovraTests/Performance/performance-thresholds.json`. One `PERF` line per metric. See `ios/JovraTests/Performance/README.md`. Nightly (on demand only): `.github/workflows/ios-nightly.yml`. |
| `scripts/ios/perf-check.py <bundle.xcresult>... [--require m1,m2] [--json-out FILE]` | Reads the T62 metrics from result bundles (XCTest launch and scroll hitch metrics, and the hosted tests' `perf-<metric>` attachments) and fails on a breach or a required metric with no value; prints the device model, never its identifier. |
| `scripts/ios/perf-negative-fold.sh` | The seeded negative run: a 200 ms sleep inside `ScoringEngine.fold`, the refold test must fail, the source is restored. Exits 0 only when the gate caught it. |

Single package directly: `swift test --package-path ios/Packages/JovraCore`.
For the macOS media suite, use `swift test --package-path ios/Packages/JovraMedia --no-parallel`.
The analysis pipeline: `swift test --package-path ios/Packages/JovraVision` (reads the rendered fixture-camera clip).
Its real capture/decoder tests otherwise start many AVFoundation sessions together; the T16 integrated
parallel run stalled, while the unchanged suite passed with explicit sequential scheduling
(see [T16 integrated evidence](../evidence/ios/t16-recovery/SCANNER.md)). This schedules tests and does not establish concurrent decoder safety.

Every script takes `SIMULATOR_ID=<udid>` (use your own simulator; see "Simulator hygiene") and
`DERIVED_DATA=<path inside your worktree>`.

## The project file is frozen

T06 landed every v1 Info.plist key and capability in `ios/project.yml`, so feature tickets never edit
the project. **After T06, only the Live Activity follow-up ticket (if the T60 spike says ship) may touch
`ios/project.yml`.** If a feature needs something the project lacks, raise it with the lead instead.
JOVRA Studio's one project edit (its two packages and its Info.plist keys) was ticket S04; see
[docs/studio/DEVELOPING.md](studio/DEVELOPING.md). The release plan's W1-02 took them out of the iPhone v1 target
again, together with HealthKit: v1 declares only what it ships.

| What | Value | For |
|---|---|---|
| `NSCameraUsageDescription`, `NSMicrophoneUsageDescription`, `NSPhotoLibraryAddUsageDescription` | usage strings | capture, optional audio, saving exports (add-only) |
| `BGTaskSchedulerPermittedIdentifiers` | `com.islanddevcrew.jovra.processing.overnight`, `com.islanddevcrew.jovra.continued.*` | the overnight processing task (iOS 18+) and user-started continued-processing tasks (iOS 26+; submit as `com.islanddevcrew.jovra.continued.<job>`) |
| `UIBackgroundModes` | `processing` | the overnight processing task |
| `CFBundleURLTypes` | `jovra` (deep links) and `$(JOVRA_DRIVE_REVERSED_CLIENT_ID)` (Drive OAuth redirect; the inert placeholder `com.islanddevcrew.jovra.drive-unconfigured` until Drive.xcconfig exists) | App Intents / Shortcuts deep links; ADR-0008 |
| `JovraDriveClientID`, `JovraDriveRedirectScheme`, `JovraDriveXcconfigLoaded` | from the xcconfig chain | `DriveClientConfiguration` |
| `JovraAppleSignInEnabled` | `$(JOVRA_APPLE_SIGN_IN_ENABLED)`, `NO` in v1 (ADR-0032) | the "Continue with Apple" switch: off, so Welcome has no Apple button and launch never checks an Apple credential |
| Entitlements | none: no `com.apple.developer.applesignin` (ADR-0032) and no `com.apple.developer.healthkit` (W1-02) | |

Removed for v1 (W1-02): HealthKit (`com.apple.developer.healthkit`, `healthkit.access`, `NSHealthUpdateUsageDescription`
and the `health` permission with its `sheet.permission.health` route), which return with T59 (Apple Health workouts);
and JOVRA Room and Studio (`NSLocalNetworkUsageDescription`, `NSBonjourServices` `_jovra-room._tcp`, the
`continued.studio-render` task, `JovraStudioEnvironment`, the `JovraStudioCore` and `JovraStudioMedia` links and
`Resources/StudioSample`), which wait behind the iPhone gates (ADR-0031). The Studio packages keep their own CI. The
fixture camera's clip and truth (`Resources/Fixtures`) are left out of the device Release build
(`EXCLUDED_SOURCE_FILE_NAMES[config=Release][sdk=iphoneos*]`); the simulator, including its Release builds, keeps
them for `FixtureCamera`. `scripts/ios/archive.sh` refuses an archive that declares or carries any of these.

Not added, deliberately: `NSHealthShareUsageDescription` (JOVRA never reads Health data), the
`workout-processing` background mode, and the continued-processing GPU entitlement
(`com.apple.developer.background-tasks.continued-processing.gpu`, device-specific and not needed for the
CPU path). Each is a lead decision if a ticket needs it.

**Unsigned simulator builds carry the app's entitlements.** The app builds with no development team and an
ad-hoc signature; Xcode writes the entitlements into the executable's `__TEXT,__entitlements` section,
which the simulator grants. `scripts/ios/check-build-config.sh` reads them back and launches the app.
Device builds need a team with the same capabilities enabled (not exercised yet: UNVERIFIED on device).
An unsigned device-SDK compile does work (`xcodebuild build -destination generic/platform=iOS
CODE_SIGNING_ALLOWED=NO`, an arm64 `iphoneos` binary with `MinimumOSVersion` 18.0, see
`evidence/ios/06-ui-harness-l10n-plist/device-sdk-build.log`), but it proves only that the code compiles
for hardware. It cannot be installed: the build Mac has no signing identity.

### Google Drive client configuration (ADR-0008)

`ios/Config/Jovra.xcconfig` sets `JOVRA_DRIVE_CLIENT_ID` to empty and `JOVRA_DRIVE_REVERSED_CLIENT_ID` to
the inert placeholder `com.islanddevcrew.jovra.drive-unconfigured` (`DriveClientConfiguration.unconfiguredScheme`;
the Drive URL type always exists and an empty `CFBundleURLSchemes` entry is invalid), and then
`#include?`s `ios/Config/Drive.xcconfig`, which is git-ignored. Without it the built Info.plist has an
empty client id and the placeholder scheme, `DriveClientConfiguration.bundled` is `.notConfigured`, and
the UI says "Awaiting Google Drive setup". To configure a build, copy `Drive.xcconfig.example` to `Drive.xcconfig`
and fill in the iOS OAuth client; never commit it (CLAUDE.md rule 5). A client id whose redirect scheme
is not its reversed form reads as `.misconfigured`, never as configured.

## Launch configuration

`ios/Jovra/Platform/LaunchConfiguration/LaunchConfiguration.swift` is compiled into the app and into
`JovraUITests`: the tests build arguments from a `LaunchConfiguration` value and the app parses the same
type, so the two cannot drift. A value the app cannot parse is logged as a problem, never silently
ignored (`LaunchConfiguration.reportedProblems`, including a `-startRoute` that names no
destination; the app then opens on Home). With no arguments, everything is live.

**Test hooks are not in the shipped app (W1-02).** Only `-appearance`, `-reduceMotion` and `-pseudoLocale` are parsed in
every build. `-demo`, `-fixtureCamera`, `-permissions`, `-archiveState`, `-startRoute`, `-library`,
`-recordFixtureSession`, `-profile` and `-appleSignIn` are parsed where `LaunchConfiguration.parsesTestHooks` is true:
Debug builds, and the Release-gate test build, which compiles Release with `JOVRA_UI_TEST_HOOKS`
(`scripts/ios/release-reachability-test.sh`). A shipped Release build skips them like any argument it does not know.
The demo stays reachable there through Welcome's "Explore a demo". The processing and import controls stay Debug-only.
`scripts/ios/check-processing-controls.sh` compiles the parser in all three configurations and checks each.

| Argument | Values | Meaning |
|---|---|---|
| `-appearance` | `system`, `light`, `dark` | also the `appearance` UserDefaults key behind Profile → Appearance |
| `-demo` | `off`, `sample` | the shipped Sample library (`spec/fixtures/sample`, bundled as `sample/`) installed into a temporary library for this launch (always badged "Sample"; the library saved on the device is not touched) |
| `-fixtureCamera` | a fixture clip id | the simulator fixture camera's source (ADR-0012) |
| `-permissions` | `camera=denied,microphone=notDetermined,...` | injected states for `camera`, `microphone`, `photosAdd`, `notifications`: `notDetermined`, `denied`, `restricted`, `authorized` |
| `-processingAnalyzer` | `steady`, `failsOnce`, `visionFixture` | Debug only. The first two simulate progress and retry without producing metrics. The third runs the fixture pipeline and writes test observations. |
| `-processingDevice` | `lowPowerOnBattery`, `tooWarm` | Debug only. Simulates a processing hold. Release uses the device’s own power and thermal readings. |
| `-archiveState` | `awaitingSetup`, `notConnected`, `connecting`, `connected`, `needsReconnect` | injected archive account state |
| `-reduceMotion` | `YES`, `NO` | forces Reduce Motion on (read it from `\.launchConfiguration` together with the system setting) |
| `-pseudoLocale` | `accented`, `doubleLength`, `rightToLeft` | also adds the matching Foundation pseudolanguage arguments |
| `-startRoute` | any destination's launch name (`AppDestination.catalog`): a tab (`home` … `profile`), `welcome`, `onboarding`, a push (`sessions.matchOverview`, `profile.settings`, …), a full-screen route (`capture`, `replay`, …) or a sheet (`sheet.pointEditor`, `sheet.permission.camera`, …) | where the app opens (example payloads) |
| `-rallyTimeline` | `on` | shows Replay's rally timeline although `audio.hitDetection` is `disabled` in the capability registry. For testing only: its values stay marked Estimated |
| `-library` | `fresh`, `facets`, `library200` | a new local library in a temporary folder for this launch; the library saved on the device is not read or changed. An explicit library selection takes precedence over `-demo sample`: `fresh` starts empty until the player installs the sample. `facets` seeds Sample sessions covering every original, analysis, review and archive state, one session in Trash and one unreadable document set aside in quarantine (T20). `library200` seeds 200 Sample sessions for the T62 scroll smoke |
| `-importSelection` | Debug only, absolute paths separated by a vertical bar | supplies synthetic picker results on the import screen. A `cloud:` prefix simulates a file waiting to download. |
| `-importStall` | Debug only, `YES` or `NO` | pauses publication of a staged import for the interruption test. Use only on an isolated test simulator. |
| `-recordFixtureSession` | whole seconds, 1–120 | the walking skeleton (T20): records a session of that length through `CaptureEngine` and the fixture camera with no recording screen, then lists it in the library |
| `-profile` | `fresh`, `onboarded`, `persistentNew`, `persistent` | the player profile store (T18): `fresh` is empty, so the launch opens on Welcome; `onboarded` holds a plain profile, so it opens in the shell; `persistentNew` empties the UI-test folder and keeps it for the next launch, which passes `persistent`. Each uses an in-memory Apple identity, never the Keychain. `XCUIApplication.jovra` sets `onboarded` unless a test names another |
| `-appleSignIn` | `succeeded`, `cancelled`, `failed` | what "Continue with Apple" answers instead of Apple's sheet (T18); `succeeded` gives a fixture identifier and the given name "Jon". No visible effect while `JOVRA_APPLE_SIGN_IN_ENABLED` is `NO` (ADR-0032) |

The iOS workflow runs the parser, analyzer registration and scheduler tests a second time with an optimized Release build. Only this simulator test build sets ENABLE_TESTABILITY=YES. Debug keeps the simulated device holds and fixture worker tests. Release checks that even a directly injected fixture cannot start analysis on a saved session.

Run `scripts/ios/check-import-controls.sh` on macOS to check both parser configurations. Release builds ignore both import controls and use the system pickers.

In UI tests: `XCUIApplication.launchJovra(contentSize: .accessibility5) { $0.appearance = .dark; $0.permissions = [.camera: .denied] }`.
Services read `@Environment(\.launchConfiguration)`; the fake/live switch is the `ServiceKey` seam below.

## Navigation and services (T07)

- **Routes.** `App/Routes/Routes.swift` types every destination of screen spec §0.1: `PreShellRoute`, per-tab pushes
  (`SessionsRoute`, `InsightsRoute`, `ProfileRoute`), `FullScreenRoute` and `SheetRoute`, all `Codable` for state
  restoration (`RouterState`, kept in scene storage; a launch with harness arguments never restores). Feature code
  calls `AppRouter.show(_:)`, `present(_:)`, `present(sheet:)` or pushes a route value.
- **Placeholders.** `App/Destinations.swift` maps each route to a type in its owning feature folder; `RouteCatalog`
  names the ticket and file. A feature ticket replaces that one file, keeping the type name and initializer, and never
  edits the router. Placeholder copy lives in the `App` table.
- **Release route gate (W1-03).** `RouteInfo.isPlaceholder` is the single availability source. `RouteAvailability`
  (`App/Routes/RouteAvailability.swift`) shows placeholders in Debug and hides them in Release: every entry point
  asks `router.allows(_:)` and hides itself, `AppRouter` refuses unavailable routes (and drops them from restored
  state), and Release offers only the modes and formats capture records, and Drive entries only with a Drive client.
  A ticket that replaces its placeholder flips the catalog entry in the same change (`AppRouterTests` fails until it
  does); its rows, buttons, steps and menu items then come back with no edit to the files that host them. Ticket
  and payload copy in `RoutePlaceholder` and `ComingLaterCard` compiles for Debug only.
- **Deep links.** `jovra://record/singles` (Start singles recording), `jovra://sessions/last-match` (Show last match:
  the newest real match, else the library) and `jovra://share-pack/<session>` (`App/Routes/DeepLink.swift`).
- **Services.** Each service declares a `ServiceKey` in its own file (`App/Services/ServiceKey.swift`): a `live()` and a
  `fake(for:)`, chosen from `LaunchConfiguration.current` (the demo flag by default). No ticket edits `JovraApp.swift`.
- **Permissions.** Read `@Environment(\.permissionsCenter)`; present `.permission(<p>)` (the in-app explanation, then
  Apple's prompt) at the moment of need, never at launch or in onboarding. `PermissionGuidance` holds the status and
  consequence copy for every state; `-permissions camera=denied` injects states.
- **Preferences and erasers.** `AppPreferences` declares every v1 preference key; each store registers a `DataEraser`
  in `DataEraserRegistry.shared` when its live instance is created.

## Capture route (T17)

`CaptureScreen` (`ios/Jovra/Features/Capture/`) is the container of the full-screen capture route. It owns the
`NativeCaptureCoordinator`, derives `CaptureRoutePhase` (`framing`, `recording`, `saved`) from the engine's confirmed
status and the library's acknowledgment, and shows that phase's view. A capture ticket fills its slot and does not
edit the container:

| Slot or seam | File | Filled by | Until then |
|---|---|---|---|
| Framing guidance | `Framing/CaptureFramingSlot.swift` | T23 | guidance text only: no court overlay and no court check |
| Score overlay | `Scoring/CaptureScoreOverlaySlot.swift` | T24 | draws nothing (no card, no score) |
| `MarkPointAction` | `Scoring/CaptureScoreOverlaySlot.swift` | T24 | `EngineMarkPointAction`, the engine's bookmark |
| Court mode | `CourtMode/CaptureCourtModeSlot.swift` | T25 | covers the preview only when the engine asks for court mode |
| `CaptureConfig` (`\.captureConfig`) | `CaptureConfig.swift` | T58 | `competitionMode` off, no `onConsentWithdrawn` hook |

- **Recording phase.** `Recording/` holds the S06 layout (`CaptureRecordingPhase`), its controls and pills, the question
  sheets (`CaptureDecisionSheet`) and every sentence it says (`CaptureRecordingCopy`). `CaptureRecordingState` reads only
  the engine's confirmed `CaptureStatus`: the REC timer leaves gaps out, "Saved through" and gaps use session time.
- **Stopped without a saved recording.** A Stop whose final save fails, the engine's own stop at low storage or
  battery whose save fails, and a failed "Delete this recording" all leave the engine stopped. The coordinator records
  which (`NativeCaptureCoordinator.stopFailure`), and the recording phase then shows `Recording/CaptureStoppedState.swift`
  instead of its controls: a "Stopped" pill with no red dot, "Stopped · Not recording", what failed, what is still on
  this iPhone, Close, and for a failed deletion "Try deleting again". Nothing is shown as saved unless the library
  acknowledged it. The journal and closed segments stay on disk, so the next launch's recovery scan finds them.
- **Live budget.** While the recording phase is up, `CaptureScreen` runs `NativeCaptureCoordinator.keepBudgetCurrent()`,
  which calls `CaptureEngine.refreshBudget()` every `budgetRefreshInterval` (10 s). The battery pill and the court-mode
  slot read that live reading; if a read fails the pill is hidden rather than showing an old level. When the engine
  stops by itself (storage or battery nearly gone) the route lands on the saved phase with the reason from the stored
  capture events, or on the stopped state above if that save fails. The simulator reports no battery level and
  stays at nominal heat, so these are tested with `FakeDeviceBudget` (`CaptureStopFailureAndBudgetTests`) and are
  device-pending on hardware.
- **The session is created when recording starts**, not while framing, so opening and closing the route leaves nothing
  in the library. "Delete this recording" stops the engine and removes the session folder through the store's Trash
  and confirmed purge, then calls `CaptureConfig.onConsentWithdrawn`.
- **Recovered-recording sheet.** `AppRoot` presents `Relaunch/RecoveredRecordingSheet.swift` from
  `LocalCaptureLibrary.reconcileAtStartup().reports`, once, at the launch that adopted the recovery. It waits while a
  full-screen route or another sheet is up, so the two presentations never collide.
- **Simulator.** The route records through the labelled "Simulator fixture camera". A DEBUG "Simulate interruption"
  control drives `CaptureEngine.interrupt`, the path a camera interruption takes. `CaptureRecordingUITests` reaches every
  state with the real engine, including a killed process and a segment replaced by undecodable bytes.

## Rally timeline (T34)

`Features/Replay/Rallies` shows the rallies heard in a recording, the hits in the one on screen and the player's
verdict on each. It appears only when the registry lists `audio.hitDetection` as `estimated` or `validated`, or with
`-rallyTimeline on`.

- **What runs.** The player taps Find rallies. `HitDetectionStage` (`Features/Processing/Analyzers/Audio`) runs through
  `VisionAnalyzer`, so it checkpoints, pauses and resumes like every other stage. It saves every sudden sound
  (`SoundOnset`); `HitDetector.hits` then chooses the hits over the whole recording, and `RallySegmenter` groups them.
- **Trying again** goes on from the last saved window and touches only this stage's files. Never pass a second attempt to
  `VisionAnalyzer` here: that empties the analysis folder, which every other stage shares.
- **What is kept.** The sounds are in the analysis folder, which another stage's retry may empty. The player's verdicts are in
  `hit-reviews/<session>.json`, append-only and matched to a hit by time, so they outlive a new run. Deleting the session
  for good deletes both. Nothing is written to the session document: no point, event or statistic comes from it.
- **What is measured.** `spec/benchmarks/audio/hitDetection.gate.json` is the one run on the held-out synthetic clips, and
  it passes. A rerun on another macOS finds the same hits up to 0.4 ms apart, because the clips' compressed sound decodes
  a few samples differently, so the test allows 1 ms. Those clips are clean clicks over hiss. Accuracy on a real court is **unverified**, which is why the registry
  still says `disabled`: its `minimumData` also asks for real sessions at several venues.
- **Not built from T34:** bounce classification, sound-travel correction, the excluded side, automatic point suggestions,
  and a `rally.segmentation` record. Rally starts match the synthetic truth; its ends do not, because a rally ends when
  the ball is dead, about a second after the last hit, and that moment makes no sound.

## Localization

English ships; Spanish is the first translation and ships after native review (story 382).

- **One String Catalog table per owned area**, in `ios/Jovra/Resources/Localization/<Table>.xcstrings`.
  The table is named after the area's folder with dots: `Capture.Framing` for
  `ios/Jovra/Features/Capture/Framing`, `Replay.RallyOnly`, `DesignSystem.Components` for
  `ios/Jovra/DesignSystem/Components`, `App` for `ios/Jovra/App`. `InfoPlist` holds the usage strings.
- **Reference the table explicitly**: `Text("Frame your court", tableName: "Capture")`,
  `String(localized: "Done", table: "Capture")` for `String` parameters,
  `.accessibilityLabel(Text("Close", tableName: "Capture"))`. Text that is never translated (the brand
  name, `hello@islanddevcrew.com`) uses `Text(verbatim:)`. Never build a sentence from fragments: use
  one key with interpolation (`"\(label): \(value), sample data"`).
- **Format numbers, dates, durations, timecodes and speeds with `JovraFormat`** (FormatStyle, locale
  aware). Percentages come from `pct(n, d)` and are only formatted there.
- **Do not commit auto-extracted changes to other tables.** Building in Xcode can add or mark keys in
  any catalog; commit only your own table's changes. The `l10n` CI job fails a PR that changes, deletes
  or renames a table outside the ticket's owned areas (a rename counts as deleting the old table) (`scripts/l10n/catalog_ownership.py`: the most specific owned area
  in `docs/spec/tickets.json` owns a table; the branch `ticket/tNN-slug` or `codex/tNN-slug` names the ticket; the
  localization owner, T06, may edit any table).
- **Literal-string lint** (`scripts/l10n/literal_lint.py`): flags string literals passed to SwiftUI text
  views and controls (`NavigationLink` included), `.accessibilityLabel`/`Hint`/`Value`, `.navigationTitle`,
  `.help`, `.alert`, `.confirmationDialog` and `.badge`, display arguments (`title:`, `message:`, …),
  display properties, `LocalizedStringKey("…")`, and `String(localized:)` without a table. Only a
  `tableName:`/`table:` that is a top-level argument of the call counts, never one inside a nested call,
  closure or interpolation: `Text("Shots \(String(localized: "rally", table: "Home"))")` is flagged. `#Preview` blocks are skipped. A line may end in
  `// l10n-lint: ignore (reason)`; a preview-only file may start with
  `// l10n-lint: ignore-file (reason)`.
- **Copy lint** (`scripts/l10n/copy_lint.py`) over every catalog key and value and every string literal in
  the app's Swift sources (`ios/Jovra`, so `Text(verbatim:)` and accessibility labels too; comments and
  the test targets are not copy): no spin rate or RPM, line calls, injury, calories, "Fastest serve" (say
  "Fastest marked serve"), "Advantage" as a format label, "Reference concept", `mailto:` or the sample
  "3.2 GB". A string that states what JOVRA does *not* do may carry `copy-lint: allow <rule> — <reason>`
  in its catalog comment, or as a trailing `// copy-lint: allow <rule> — <reason>` on its Swift line.
- **Pseudo-locale**: `-pseudoLocale accented` wraps every catalog string in `[# … #]` with accents;
  anything that bypassed the catalogs shows up unchanged. `PseudoLocaleUITests` runs all five tabs this
  way and asserts the textClipped audit (tab bar titles included) and that every visible text with
  words in it is bracketed (FormatStyle output such as "6h 42m" is localized by Foundation and exempt).
  It also checks the tab titles with `-pseudoLocale doubleLength` and at AX5: the textClipped audit on
  the tab bar, and (double length) each title read back from the screen with on-device text
  recognition, which fails on "…" or a missing word. A long tab title wraps onto up to three lines and
  only then shrinks (to 75 % at most); it is never truncated.

## Session setup (T21)

The Record tab is S04. `SessionSetupStore` (`Features/Record`, a `ServiceKey`) holds the `SessionSetup` draft the tab
and its sheets edit, writes it to `Application Support/JOVRA/setup/last-session-setup.json` on every change (the next
session's default) and registers the `sessionSetup` eraser. "Check camera position" presents
`.capture(SessionSetupDraft(setup))`: `sessionSetup` carries everything decided; `captureChoices` is filled only when
today's capture screen can record the chosen format exactly (singles, one or three tie-break sets with lets), never a
substitute. Otherwise `SessionSetupDraft.captureSupport` is `.formatUnavailable` (or `.modeUnavailable` for doubles and
practice) and capture shows why instead of its own form. Capture records with `CaptureRecordingPlan`: the preset chosen
on S04 (the first offered one when the remembered preset is not offered, as the camera row shows) and the microphone
choice (off: no sound, never asks; on: sound when allowed, the in-app explanation first when iOS has not asked yet).
The camera preset row lists `CaptureFormatCatalog` options (JovraMedia): the back camera's own formats on a device, the
fixture clip's format on the simulator. "Played before" chips come from `RecentPlayers`: a person's id is derived from
their name (`recent-` + FNV-1a), because saved sessions use session-local ids (`player-a`/`player-b`); anyone already
named in a seat is not offered, and `SetupProblem.samePlayerTwice` blocks one id in two seats. Sheet audits:
`SessionSetupSheetAuditUITests` audits each sheet at every scroll position in light, dark and AX5, one test per sheet
and variant: positions half a screen apart reached by held drags (no fling), the last one the sheet's end with Done
whole, one `performAccessibilityAudit` call per iOS audit type (a single `.all` call, reserved bits included, runs out
of time on the format sheet), and an `audit-positions-<variant>-<sheet>` attachment listing every audited position.
Issues on elements the scroll view cuts or hides at a position are set aside there and judged where the element is
whole. DEBUG launch environment for UI tests:

| Variable | Effect |
|---|---|
| `JOVRA_SETUP_RESET=1` | forget the remembered setup at launch (`launchJovra` sets it; set `0` to test the memory) |
| `JOVRA_DEVICE_BUDGET=roomy\|lowStorage\|almostFull\|lowBattery\|warm` | a synthetic `DeviceBudget` for the pre-flight strip |
| `JOVRA_ROUTE_PROBE=1` | exposes the presented full-screen route's JSON as the value of `route.payload` |

## UI-test support (`ios/JovraUITests/Support`)

| Helper | Use |
|---|---|
| `XCUIApplication.launchJovra(contentSize:_:)` | launch with a `LaunchConfiguration` and an optional Dynamic Type size |
| `auditScreen(app, for:)` | `performAccessibilityAudit` over the whole scrolling screen with the documented exceptions below |
| `assertHitTargets(in:exempt:)` | every hittable control at least 44 × 44 pt |
| `attachScreenshot(app, name:)` | a named screenshot, exported by `ui-test.sh`; name reference pairs `sNN-<appearance>-<what>`; a bad name is a recorded test failure, not a crash |
| `assertBriefCopy(screen:in:corrections:excluding:)`, `BriefCopy.expected(screen:)` | copy from `design-reference/brief/screens.json` with the spec's honesty corrections (Photos "Not needed for import" / "Add-only", "Best of 3 · Ad · Tie-break at 6–6", "+4 percentage points", "Fastest marked serve", provider "Demo", no "Reference concept", no "3.2 GB", no "Estimated from calibrated video"); add a screen's own deliberate differences through `corrections` |
| `startSinglesCapture(sessionName:me:opponent:)`, `fillPlayers(_:sessionName:)`, `finishSheet()`, `reveal(_:in:)` | session setup (T21) as a player does it: Record tab → players sheet → "Check camera position"; `reveal` scrolls until an element is tappable above the tab bar |

### Side-by-side evidence

The references are AI-generated rasters, so pixel diffs mean nothing. Name screenshots that match a
reference `sNN-…`, run `scripts/ios/side_by_side.py evidence/ios/<ticket>`, compare each pair, and add
one line per screenshot to `evidence/ios/<ticket>/reviews.txt`:
`s03-light-home: <reviewer> — <verdict and notes>`. The page is written only when every pair has one.
Screen numbers pick the folder: 01–20 `design-reference/screens`, 21–40 `design-reference/studio/screens`,
41 and up `design-reference/adaptive/screens` (Android, watchOS, Wear OS and the iOS fold screens 71–72).

## What the UI smoke test checks

`JovraSmokeUITests` launches the app with `-appearance light|dark|system` (the Profile → Appearance
preference, read from `UserDefaults`), visits every tab, asserts the heading, the selected state and
44 pt targets, attaches a screenshot, and runs `performAccessibilityAudit()` on each tab and on the
full-screen capture route. `testEveryTabAtLargestAccessibilityTextSize` repeats the tour at the
largest accessibility text size (AX5, launched with `-UIPreferredContentSizeCategoryName
UICTContentSizeCategoryAccessibilityXXXL`). It asserts that the tab bar stays one compact row, that each
English tab title is one line high (an item shorter than icon, gaps, dot and 1.5 caption lines at the
xxxLarge cap; a second line would add a whole line), and that the Sessions filter pills stack instead of
breaking words. Long translations may wrap a tab title onto up to three lines; `PseudoLocaleUITests`
covers those. It attaches `ax5-*` screenshots and audits every tab.

Dark appearance uses five independent launches in `testHomeInDarkAppearance`,
`testSessionsInDarkAppearance`, `testRecordInDarkAppearance`, `testInsightsInDarkAppearance`
and `testProfileInDarkAppearance` (#561). Each keeps the tab's heading, selected state, VoiceOver
label, 44 pt targets, brand check and `dark-1-home` through `dark-5-profile` screenshot names.
Each audits the complete tab with all audit types. A timeout fails that case immediately, without
the per-type timeout fallback. The light and AX5 tours keep their existing behavior.

Each audit runs on the screen as first shown, then again one, two, and more slow swipes further
down, until the end of the screen. Content first seen cut off at the bottom is therefore audited
fully visible at a later step.

The audit scrolls the page by itself (in the T06 run by 22 pt to 2,017 pt; at AX5 it often returns to
the top). A contrast or element-detection issue found while it moved the page was sampled from pixels
that no longer sit under the reported frames: on `JOVRA-T06`, Home's "This week", the stat tiles and
Profile's "Preferences" all failed contrast this way (`evidence/ios/06-ui-harness-l10n-plist/ui-test-full-suite.log`).
So when the page moved during an audit, those issues are set aside, logged, and the audit is repeated
once at the settled position, where every issue counts. Limitation: a set-aside element is judged again
only where that repeat finds it; it may be clipped there (and so exempt), in which case its verdict comes
from another step's audit.

There are three documented audit exceptions, and the test logs every issue it ignores:

- **Dynamic Type on tab bar titles.** Like the system tab bar, `JovraTabBar` caps its titles at
  `xxxLarge` and offers the Large Content Viewer (touch and hold). The audit reports the cap as a Dynamic
  Type issue. Only the dynamicType audit, and only inside the tab bar's frame, is exempt: text clipping
  on a tab title always fails.
- **Contrast and element detection on clipped content.** This covers a non-tab-bar element under the
  status-bar backdrop, or one reaching into the tab bar or within 16 pt of it. The audit's sampling
  there takes in the backdrop, the bar and the chartreuse Record circle, not the element, and its text
  recognition reports text it cannot match to an element ("Potentially inaccessible text", as on Home's
  "Your game, in focus." under the status bar). Every other audit type fails wherever the element is. SwiftUI keeps off-screen scroll content in the
  tree. Tab bar items are always checked. Each slow swipe moves the page by more than 16 pt and by
  less than the visible height, and every screen ends with 32 pt of padding. So every element is
  audited clear of the bar at some step.
  On a full-screen page with a fixed header, the same rendering-only rule uses the actual scroll
  viewport intersected with the app frame: the issue must match a descendant of that scroll view
  by type, identifier, label and frame, and be vertically cropped by that viewport. A fixed header
  control or a fully visible scrolling element remains checked. Text clipping, touch targets and
  semantic findings remain failures even for an occluded scrolling element. `ScrollViewportAuditTests`
  includes visible-content, fixed-header, invalid-viewport and non-rendering negative controls.
- **Contrast on a lone dash.** A value that is only "—" (a rate with no data, T12) covers too few pixels
  for the renderer to measure. Only the contrast audit, and only on an element whose label is nothing but
  a dash, is exempt; the tile also speaks "no data", and its colour role is proved by
  `ColorRoleContrastTests`. `AuditExceptionTests` holds the negative controls.

One further exception is opt-in per call (`auditScreen(app, allowUnplacedContrastUnderTabBar: true)`) and is
used only by S07's AX5 results audit (T26):

- **Unplaced contrast under the tab bar.** A contrast finding with no element whose description is exactly
  "Contrast failed for SwiftUI.AccessibilityNode", at the settled position on a tab screen, while some
  scroll-content text reaches into the tab bar's 16 pt band or lies beneath it. The audit names a SwiftUI child
  node it cannot hand back as an element, so the clipped-content rule cannot place it. Each use is logged with
  the text under the bar and its frames; on S07 that was the Files and Google Drive tiles' text, which passes
  the full audit, contrast included, on the AX5 sources state with no exception. `AuditExceptionTests` holds
  the negative controls (a placed element, another description, another audit type, no text under the bar).

Two robustness rules sit beside them, and neither drops a finding. A rendered finding that has no
element (text recognition) is set aside like the others when the audit moved the page, and counts on the
repeat at the settled position. When XCTest reports "Audit failed to complete in time", the same audit is
repeated one type at a time, and together those parts are exactly the types first asked for.

Contrast for every colour role is also enforced independently by `ColorRoleContrastTests`: text roles
≥ 4.5:1 and graphic roles (markers, the REC dot, chart lines) ≥ 3:1, in light, dark and Increase Contrast,
with translucent roles composited over their worst-case backdrop. A role that is neither paired nor
classified as a surface fails the suite.

To audit the component gallery with Increase Contrast on, switch the simulator and tell the test runner:

```bash
xcrun simctl ui "$SIMULATOR_ID" increase_contrast enabled
TEST_RUNNER_JOVRA_EXPECT_INCREASED_CONTRAST=1 scripts/ios/ui-test.sh \
  -only-testing JovraUITests/DesignSystemGalleryUITests/testEveryScenarioInIncreasedContrast
xcrun simctl ui "$SIMULATOR_ID" increase_contrast disabled
```

## Simulator hygiene

UI tests need the simulator to themselves. Evidence screenshots show the simulator's real status bar.
If another app on a shared simulator opened ours, a stray "◀ <other app>" back-link can appear in it.
Check the exported screenshots before posting them. If another session (for example a Maestro driver) is using
the default simulator, create a dedicated one and point the scripts at it:

```sh
UDID=$(xcrun simctl create "Jovra iPhone 17 Pro" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro com.apple.CoreSimulator.SimRuntime.iOS-26-5)
SIMULATOR_ID=$UDID scripts/ios/ui-test.sh
xcrun simctl delete "$UDID"   # when done
```

**Leftover test daemon.** After an audit times out ("Audit failed to complete in time", XCTest error -56) the
`testmanagerd` inside that simulator keeps computing after the run has ended. It has been seen using 3 to 11
cores for hours, which slows the other simulators until their audits time out as well. `scripts/ios/test.sh` and
`scripts/ios/ui-test.sh` stop this simulator's daemon before and after each run (`stop_leftover_test_daemon` in
`scripts/ios/common.sh`; skipped while another `xcodebuild` is using the simulator). If you run `xcodebuild test`
directly, check `ps -Ao pcpu,etime,args -r | head` afterwards and stop a busy `testmanagerd` yourself, or shut
the simulator down.

Resolved in T06: on a freshly created iPhone 17 Pro / iOS 26.5 simulator (`JOVRA-T06`),
`performAccessibilityAudit` reported contrast failures on high-contrast text such as Home's "This week"
after a scroll step, on `main` as well. The audit had scrolled the page itself while sampling; the
repeat-after-move rule above removes those false failures (evidence: `main-baseline-smoke.log`, the
full class on `main`, against `ui-test-full-suite.log`).

### Opt-in partial recovery process relaunch

Use `PartialRecoveryRelaunchUITests` only on a fresh dedicated iOS simulator named
`JOVRA-PartialRecovery-<token>`, where the token is 12 lowercase hexadecimal characters. Use
an isolated generated project spec with only the app target's bundle identifier changed to
`com.islanddevcrew.jovra.partial-recovery-<token>`. Leave the tracked project spec intact.
Keep one owned DerivedData directory and separate result bundles for the three phases. Check the
8 GiB disk floor before building or starting a phase. Use an English simulator and synthetic
FixtureCamera content. Keep the simulator and isolated app exclusively available to this harness.

Build for testing once, then run each method separately with `test-without-building`,
`-parallel-testing-enabled NO`, and the dedicated simulator UUID. Pass
`TEST_RUNNER_JOVRA_PARTIAL_RECOVERY_TOKEN=<token>` to each invocation. Require a Passed receipt
for the selected method with an executed test. Stop on any setup failure, skip or test failure.

1. Run `testRecordTwoSegmentsAndTerminateBeforeSave`. The app writes and pauses twice, then the
   test verifies its process stopped before any session save. With that receipt and the app
   still stopped, record a read-only pending receipt. Keep the app stopped across both commands.

   ```sh
   python3 scripts/ios/partial_recovery_fixture.py --simulator "$SIMULATOR_ID" \
     --token "$JOVRA_RECOVERY_TOKEN" --confirmed-stopped pending > "$JOVRA_RECOVERY_RECEIPTS/pending.json"
   python3 scripts/ios/partial_recovery_fixture.py --simulator "$SIMULATOR_ID" \
     --token "$JOVRA_RECOVERY_TOKEN" --confirmed-stopped damage \
     --pending "$JOVRA_RECOVERY_RECEIPTS/pending.json" > "$JOVRA_RECOVERY_RECEIPTS/seed.json"
   ```

2. Read `sessionID` from the seed receipt and pass it as
   `TEST_RUNNER_JOVRA_PARTIAL_RECOVERY_SESSION_ID`. Run
   `testFirstColdLaunchRecoversAndOpensPartialRecording`. After the successful test has
   stopped the app, take the first host snapshot.

   ```sh
   python3 scripts/ios/partial_recovery_fixture.py --simulator "$SIMULATOR_ID" \
     --token "$JOVRA_RECOVERY_TOKEN" --confirmed-stopped snapshot \
     --seed "$JOVRA_RECOVERY_RECEIPTS/seed.json" > "$JOVRA_RECOVERY_RECEIPTS/adopted.json"
   ```

3. Run `testNextColdLaunchKeepsPartialRecordingWithoutAnnouncingAgain` with the same
   token and session ID. After it stops the app, repeat the snapshot command to a new file
   and compare it byte-for-byte to `adopted.json`.

The host helper accepts only the token-matched simulator and app container, one unacknowledged
synthetic session and two finalized fixture segments. It keeps verified directories open throughout
the operation and requires the pre-damage receipt to match the exact files before replacing the
first segment with fixed synthetic damage. The stopped flag records the operator's confirmation;
it does not reserve the app process. The snapshots check original bytes, journal, recovered metadata and file
identity across the launches. Keep these receipts in the private test directory. This procedure
exercises a real simulator app restart and synthetic recovery. Live camera crash-loss and
physical-device behavior require separate acceptance.

## Archive, export and validate (T63)

`scripts/ios/archive.sh` builds the Release archive App Store Connect needs, checks it, and (with a team) exports
and validates it. It never uploads: the committed `scripts/ios/ExportOptions-AppStore.plist` exports to disk
(`method` `app-store-connect`, `destination` `export`), and the script has no upload step.

**Where it writes.** The founder's build Mac runs it under the build-storage wrapper, which sets `IDC_BUILD_ROOT`
on the external drive:

```sh
idc-ssd-build -- scripts/ios/archive.sh          # writes under $IDC_BUILD_ROOT/jovra-archive/
scripts/ios/archive.sh --output <dir>            # anywhere else; --output wins over IDC_BUILD_ROOT
```

With neither it stops and creates nothing (there is no default location). Each run writes
`jovra-archive/<MARKETING_VERSION>-<build number>/`: `Jovra.xcarchive`, `export/Jovra.ipa` (signed runs), one log
per step and `build-info.json` (versions, signed, exported, validated, commit, Xcode). DerivedData is shared at
`jovra-archive/DerivedData` unless `DERIVED_DATA` is set. It prints the paths and the free space on the output
volume (and the system data volume, when different) before and after, and refuses to start with less than
`JOVRA_ARCHIVE_MIN_FREE_GB` (default 8) GB free. The floor must be a whole number of GB; any other value (`0.5`,
`1e3`, `abc`) stops the run before anything is built. A cold unsigned run on the build Mac took about 5 minutes and
used about 0.5 GB (a 100 MB archive and 400 MB of DerivedData).

**Versions.** `MARKETING_VERSION` is the project's (`ios/project.yml`). `CURRENT_PROJECT_VERSION` is a build-setting
override: `--build-number <n>` (one to three period-separated integers), or by default the UTC time as
`YYYYMMDDHHMMSS`, which only grows, so every upload-ready build has a higher build number than the last. The
script checks both values in the archived app's `Info.plist`, that it is an `iphoneos` arm64 build, and that
`SampleMedia/bundle-status.json` says `bundled`.

**Sample media first.** It runs `render.py --check --set sample` before archiving, because the Release build's
sample-media phase refuses `JOVRA_SKIP_SAMPLE_MEDIA` (the demo needs its video). `--check` renders what is
missing into `.cache/media/` and never rewrites committed ground truth.

**Signing.** Copy `ios/Config/Signing.example.xcconfig` to `ios/Config/Signing.xcconfig` (git-ignored, never
committed) and set `DEVELOPMENT_TEAM`. Only this script reads it, passing the team to `xcodebuild archive` with
automatic signing and `-allowProvisioningUpdates`, so simulator builds and `check-build-config.sh` stay unsigned.
The team id is never printed to the terminal (the step logs in the output folder keep it). Without the file the run is an **unsigned archive build check only**
(`CODE_SIGNING_ALLOWED=NO`): it proves the Release device build compiles, bundles the sample media and carries the
right versions, but nothing is exported or validated, and the script says so. A file still holding the
placeholder, or a malformed team, is an error rather than a silent unsigned run.

**Validation.** Only with a signed export and both `APP_STORE_CONNECT_API_KEY_ID` and
`APP_STORE_CONNECT_API_ISSUER_ID` in the environment (plus `APP_STORE_CONNECT_API_KEY_PATH` when `altool` cannot
find the `.p8` in its usual folders) does it run `xcrun altool --validate-app` on the `.ipa`. `notarytool` does not
apply: notarization is for apps distributed outside the App Store. Without credentials it stops after the export
and says the build is not validated.

**What has been proven.** The unsigned path, end to end on the build Mac with output on an external volume
(`evidence/ios/t63-archive-pipeline/`). The signed archive, export and validation need the founder's team and
credentials and remain unverified until the founder runs them. `scripts/ios/tests/test_archive.py` (CI job `l10n`)
covers the script's decisions with fake `xcodebuild` and `xcrun`.

## Disk hygiene

The build Mac is short on disk. Always build with `-derivedDataPath .derivedData` (the scripts do),
never into `~/Library/Developer/Xcode/DerivedData`, keep a single derived-data directory, and delete
it when you finish a ticket: `rm -rf .derivedData`.

## CI (`.github/workflows/ci.yml`)

- `jovra-core` (required): `swift test` in `ios/Packages/JovraCore` inside the `swift:6.1` container on Ubuntu.
- `l10n`: `scripts/l10n/check.sh` on Ubuntu: the localization, side-by-side and archive tools' own tests
  (negative tests included), the literal-string lint, the copy lint, and on pull requests the String
  Catalog ownership check against the base branch.
- `media-fixtures`: on Ubuntu, `render.py --check` (renders with apt's ffmpeg and requires the committed
  decoded-frame hashes) and `scripts/spec/validate.py`.
- `ios-app` (its own workflow, `.github/workflows/ios-app.yml`): runs by itself on every pull request
  and main push that touches `ios/`, `spec/`, `scripts/media/` or `scripts/ci/`, and on `workflow_dispatch`. On macOS
  it runs both package test suites, generates the project, builds the app and runs `JovraTests`, then runs
  the privacy manifest check on the Release app. It is
  path-filtered, so it must not be made a required check. Simulator UI suites run on the build Mac,
  and their evidence goes on the PR (ADR-0006).

## Evidence

A ticket is done when a check that could fail has passed (CLAUDE.md rule 9). Attach command output,
test counts, the simulator id and the screenshots from `evidence/ios/<ticket>/` to the PR. Report
simulator results, device results and store readiness separately.
