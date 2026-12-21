import Testing
@testable import Jovra

/// LaunchConfiguration is the contract between the app and its UI tests: the tests build launch
/// arguments with it and the app parses them back. Expected values are hand-written literals.
@Suite("Launch configuration")
struct LaunchConfigurationTests {
    @Test("no arguments means live behaviour everywhere")
    func defaults() {
        let configuration = LaunchConfiguration(arguments: ["/path/to/Jovra"])
        #expect(configuration.appearance == nil)
        #expect(configuration.demo == .off)
        #expect(configuration.fixtureCamera == nil)
        #expect(configuration.permissions.isEmpty)
        #expect(configuration.archiveState == nil)
        #expect(configuration.reduceMotion == false)
        #expect(configuration.pseudoLocale == nil)
        #expect(configuration.startRoute == nil)
        #expect(configuration.processingAnalyzer == nil)
        #expect(configuration.processingDevice == nil)
        #expect(configuration.rallyTimeline == nil)
        #expect(configuration.library == nil)
        #expect(configuration.profile == nil)
        #expect(configuration.appleSignIn == nil)
        #expect(configuration.importSelection.isEmpty)
        #expect(configuration.importStall == false)
        #expect(configuration.problems.isEmpty)
    }

    @Test("parses every supported argument, ignoring system arguments around them",
          .enabled(if: LaunchConfiguration.parsesTestHooks))
    func parsesEverything() {
        let configuration = LaunchConfiguration(arguments: [
            "/path/to/Jovra",
            "-appearance", "dark",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
            "-demo", "sample",
            "-fixtureCamera", "baseline-rally",
            "-permissions", "camera=denied,microphone=notDetermined",
            "-permissions", "notifications=restricted",
            "-archiveState", "needsReconnect",
            "-reduceMotion", "YES",
            "-pseudoLocale", "accented",
            "-NSAccentuateLocalizedStrings", "YES",
            "-startRoute", "insights",
            "-processingAnalyzer", "failsOnce",
            "-processingDevice", "lowPowerOnBattery",
            "-rallyTimeline", "on",
            "-library", "fresh",
            "-profile", "persistentNew",
            "-appleSignIn", "cancelled",
        ])
        #expect(configuration.appearance == .dark)
        #expect(configuration.demo == .sample)
        #expect(configuration.fixtureCamera == "baseline-rally")
        #expect(configuration.permissions == [.camera: .denied, .microphone: .notDetermined, .notifications: .restricted])
        #expect(configuration.archiveState == .needsReconnect)
        #expect(configuration.reduceMotion)
        #expect(configuration.pseudoLocale == .accented)
        #expect(configuration.startRoute == "insights")
        #if DEBUG
        #expect(configuration.processingAnalyzer == .failsOnce)
        #expect(configuration.processingDevice == .lowPowerOnBattery)
        #expect(configuration.rallyTimeline == .on)
        #else
        #expect(configuration.processingAnalyzer == nil)
        #expect(configuration.processingDevice == nil)
        #expect(configuration.rallyTimeline == nil)
        #endif
        #expect(configuration.library == .fresh)
        #expect(configuration.profile == .persistentNew)
        #expect(configuration.appleSignIn == .cancelled)
        #expect(configuration.problems.isEmpty)
    }

    @Test("each isolated library mode survives parsing and serialization", .enabled(if: LaunchConfiguration.parsesTestHooks), arguments: [
        ("fresh", LaunchConfiguration.Library.fresh),
        ("relaunchable", .relaunchable),
        ("relaunch", .relaunch),
        ("facets", .facets),
        ("library200", .library200),
    ])
    func isolatedLibraryModes(raw: String, expected: LaunchConfiguration.Library) {
        let configuration = LaunchConfiguration(arguments: ["Jovra", "-library", raw])
        #expect(configuration.library == expected)
        #expect(configuration.problems.isEmpty)
        #expect(LaunchConfiguration(arguments: ["Jovra"] + configuration.arguments) == configuration)
    }

    @Test("bad values are reported, never silently ignored", arguments: [
        (["-appearance", "sepia"], "-appearance: unknown value “sepia” (expected system, light, dark)"),
        (["-permissions", "camera=maybe"], "-permissions: unknown state “maybe” for camera (expected notDetermined, denied, restricted, authorized)"),
        (["-permissions", "location=denied"], "-permissions: unknown permission “location” (expected camera, microphone, photosAdd, notifications)"),
        (["-permissions", "health=denied"], "-permissions: unknown permission “health” (expected camera, microphone, photosAdd, notifications)"),
        (["-permissions", "camera"], "-permissions: “camera” is not permission=state"),
        (["-reduceMotion", "sometimes"], "-reduceMotion: unknown value “sometimes” (expected YES or NO)"),
        (["-archiveState"], "-archiveState: missing value"),
        (["-processingAnalyzer", "real"], "-processingAnalyzer: unknown value “real” (expected steady, failsOnce, visionFixture)"),
        (["-library", "shared"], "-library: unknown value “shared” (expected fresh, relaunchable, relaunch, facets, library200)"),
        (["-processingDevice", "hot"], "-processingDevice: unknown value “hot” (expected lowPowerOnBattery, tooWarm)"),
        (["-rallyTimeline", "maybe"], "-rallyTimeline: unknown value “maybe” (expected on)"),
        (["-profile", "shared"], "-profile: unknown value “shared” (expected fresh, onboarded, persistentNew, persistent)"),
        (["-appleSignIn", "maybe"], "-appleSignIn: unknown value “maybe” (expected succeeded, cancelled, failed)"),
    ])
    func reportsProblems(arguments: [String], problem: String) {
        let configuration = LaunchConfiguration(arguments: ["Jovra"] + arguments)
        #if !DEBUG
        if ["-processingAnalyzer", "-processingDevice", "-rallyTimeline"].contains(arguments.first) {
            #expect(configuration.problems.isEmpty)
            #expect(configuration.processingAnalyzer == nil)
            #expect(configuration.processingDevice == nil)
            #expect(configuration.rallyTimeline == nil)
            return
        }
        #endif
        if !LaunchConfiguration.parsesTestHooks, Self.testHookKeys.contains(arguments[0]) {
            // The shipped Release build skips a test hook like any argument it does not know.
            #expect(configuration.problems.isEmpty)
            #expect(configuration == LaunchConfiguration())
            return
        }
        #expect(configuration.problems == [problem])
    }

    @Test("the arguments a UI test builds parse back to the same configuration")
    func roundTrip() {
        var configuration = LaunchConfiguration()
        configuration.appearance = .light
        configuration.demo = .sample
        configuration.fixtureCamera = "baseline-rally"
        configuration.permissions = [.photosAdd: .authorized, .notifications: .denied]
        configuration.archiveState = .awaitingSetup
        configuration.reduceMotion = true
        configuration.pseudoLocale = .doubleLength
        configuration.startRoute = "capture"
        configuration.processingAnalyzer = .steady
        configuration.processingDevice = .tooWarm
        configuration.rallyTimeline = .on
        configuration.library = .fresh
        configuration.profile = .onboarded
        configuration.appleSignIn = .failed
        configuration.importSelection = ["/tmp/a.mov", "cloud:/tmp/b clip.mp4"]
        configuration.importStall = true

        let parsed = LaunchConfiguration(arguments: ["Jovra"] + configuration.arguments)
        // Configuration equality compares serialized arguments. Check stored
        // properties too, since a Release serializer strips these controls.
        #if DEBUG
        #expect(parsed.processingAnalyzer == .steady)
        #expect(parsed.processingDevice == .tooWarm)
        #expect(parsed.importSelection == ["/tmp/a.mov", "cloud:/tmp/b clip.mp4"])
        #expect(parsed.importStall)
        #else
        #expect(parsed.processingAnalyzer == nil)
        #expect(parsed.processingDevice == nil)
        #expect(parsed.importSelection.isEmpty)
        #expect(!parsed.importStall)
        #endif
        #expect(parsed == configuration)
        #expect(parsed.problems.isEmpty)
    }

    @Test("a pseudo-locale also switches on the matching system pseudolanguage")
    func pseudoLocaleSystemArguments() {
        var configuration = LaunchConfiguration()
        configuration.pseudoLocale = .accented
        #expect(configuration.arguments == [
            "-pseudoLocale", "accented",
            "-NSAccentuateLocalizedStrings", "YES",
            "-NSSurroundLocalizedStrings", "YES",
        ])
    }

    @Test("the start route selects any destination by its launch name; anything else is reported",
          .enabled(if: LaunchConfiguration.parsesTestHooks))
    func startRoute() {
        #expect(LaunchConfiguration(arguments: ["Jovra", "-startRoute", "profile"]).startDestination == .tab(.profile))
        #expect(LaunchConfiguration(arguments: ["Jovra", "-startRoute", "capture"]).startDestination == .fullScreen(.capture(nil)))
        #expect(LaunchConfiguration(arguments: ["Jovra", "-startRoute", "sheet.trash"]).startDestination == .sheet(.trash))
        let unknown = LaunchConfiguration(arguments: ["Jovra", "-startRoute", "nowhere"])
        #expect(unknown.startDestination == nil)
        #expect(unknown.unresolvedStartRoute == "nowhere")
    }

    @Test("every problem the app logs at launch, an unknown start route included",
          .enabled(if: LaunchConfiguration.parsesTestHooks))
    func reportedProblems() {
        let unknown = LaunchConfiguration(arguments: ["Jovra", "-startRoute", "nowhere", "-reduceMotion", "sometimes"])
        #expect(unknown.reportedProblems == [
            "-reduceMotion: unknown value “sometimes” (expected YES or NO)",
            "-startRoute: unknown route “nowhere” (expected a launch name from AppDestination.catalog, such as home, replay, sessions.matchOverview or sheet.pointEditor)",
        ])
        #expect(LaunchConfiguration(arguments: ["Jovra", "-startRoute", "insights"]).reportedProblems.isEmpty)
        #expect(LaunchConfiguration(arguments: ["Jovra", "-startRoute", "capture"]).reportedProblems.isEmpty)
        #expect(LaunchConfiguration(arguments: ["Jovra"]).reportedProblems.isEmpty)
    }

    static let testHookKeys: Set<String> = [
        "-demo", "-fixtureCamera", "-permissions", "-archiveState", "-startRoute", "-library",
        "-recordFixtureSession", "-profile", "-appleSignIn",
    ]

    /// W1-02: one launch carrying every UI-test key with a valid value.
    static let everyTestHook = [
        "-demo", "sample", "-fixtureCamera", "baseline-rally", "-permissions", "camera=denied",
        "-archiveState", "connected", "-startRoute", "insights", "-library", "fresh",
        "-recordFixtureSession", "10", "-profile", "onboarded", "-appleSignIn", "succeeded",
    ]

    @Test("Debug and the Release-gate test build parse every UI-test launch key",
          .enabled(if: LaunchConfiguration.parsesTestHooks))
    func testHooksParsed() {
        let configuration = LaunchConfiguration(arguments: ["Jovra"] + Self.everyTestHook + ["-appearance", "dark"])
        #expect(configuration.demo == .sample)
        #expect(configuration.fixtureCamera == "baseline-rally")
        #expect(configuration.permissions == [.camera: .denied])
        #expect(configuration.archiveState == .connected)
        #expect(configuration.startRoute == "insights")
        #expect(configuration.library == .fresh)
        #expect(configuration.recordFixtureSessionSeconds == 10)
        #expect(configuration.profile == .onboarded)
        #expect(configuration.appleSignIn == .succeeded)
        #expect(configuration.appearance == .dark)
        #expect(configuration.problems.isEmpty)
    }

    @Test("the shipped Release build ignores every UI-test launch key and keeps the arguments around them",
          .enabled(if: !LaunchConfiguration.parsesTestHooks))
    func testHooksIgnoredInRelease() {
        let configuration = LaunchConfiguration(arguments: ["Jovra"] + Self.everyTestHook + ["-appearance", "dark"])
        var expected = LaunchConfiguration()
        expected.appearance = .dark
        #expect(configuration == expected)
        #expect(configuration.demo == .off)
        #expect(configuration.fixtureCamera == nil)
        #expect(configuration.permissions.isEmpty)
        #expect(configuration.archiveState == nil)
        #expect(configuration.startRoute == nil)
        #expect(configuration.library == nil)
        #expect(configuration.recordFixtureSessionSeconds == nil)
        #expect(configuration.profile == nil)
        #expect(configuration.appleSignIn == nil)
        #expect(configuration.problems.isEmpty)
    }
}
