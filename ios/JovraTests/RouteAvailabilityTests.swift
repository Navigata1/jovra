import Foundation
import JovraCore
import Testing
@testable import Jovra

/// The Release route gate (W1-03): a catalog entry that is still a placeholder is reachable only in a
/// build that shows placeholders (Debug). Each test states the policy explicitly, so the suite proves
/// both builds whatever configuration it runs in; `buildPolicyMatchesConfiguration` proves which policy
/// the running configuration actually ships.
@MainActor
@Suite("Route availability")
struct RouteAvailabilityTests {
    static let release = RouteAvailability(showsPlaceholders: false, isDriveConfigured: false)
    static let releaseWithDrive = RouteAvailability(showsPlaceholders: false, isDriveConfigured: true)
    static let debug = RouteAvailability(showsPlaceholders: true, isDriveConfigured: false)

    // MARK: The build's own policy

    @Test("Debug builds show placeholders; Release builds never do")
    func buildPolicyMatchesConfiguration() {
        #if DEBUG
        #expect(RouteAvailability.build.showsPlaceholders)
        #else
        #expect(!RouteAvailability.build.showsPlaceholders)
        #expect(!RouteAvailability.build.allows(.push(.profile(.racketVault))))
        #expect(!RouteAvailability.build.tabs.contains(.insights))
        #endif
        #expect(RouteAvailability.build.isDriveConfigured == DriveClientConfiguration.bundled.isConfigured)
    }

    // MARK: The catalog is the single source

    @Test("Release allows exactly the catalog entries that are not placeholders",
          arguments: AppDestination.catalog)
    func releaseFollowsTheCatalog(destination: AppDestination) {
        let drive: Set<String> = ["sheet.driveAccount", "sheet.restore", "profile.spaceSaver"]
        let expected = !destination.info.isPlaceholder && !drive.contains(destination.info.launchName)
        #expect(Self.release.allows(destination) == expected, "\(destination.info.launchName)")
    }

    @Test("Debug allows every catalog destination, placeholders included", arguments: AppDestination.catalog)
    func debugAllowsEverything(destination: AppDestination) {
        #expect(Self.debug.allows(destination), "\(destination.info.launchName)")
    }

    @Test("the Insights tab is a placeholder until T48 makes it real, so Release has four tabs")
    func insightsTab() {
        #expect(AppDestination.tab(.insights).info.isPlaceholder == InsightsView.isPlaceholder)
        #expect(InsightsView.isPlaceholder, "flip InsightsView.isPlaceholder when the tab is real (W4-03)")
        #expect(Self.release.tabs == [.home, .sessions, .record, .profile])
        #expect(Self.debug.tabs == AppTab.allCases)
    }

    @Test("Drive-backed entries need a configured Drive client as well as a real screen")
    func driveEntries() {
        let drive: [AppDestination] = [.sheet(.driveAccount), .sheet(.restore(nil)), .push(.profile(.spaceSaver))]
        for destination in drive {
            #expect(!Self.release.allows(destination))
            #expect(Self.releaseWithDrive.allows(destination) == !destination.info.isPlaceholder)
        }
        #expect(!Self.release.showsDriveBackup, "no 'Backing up' row without a Drive client")
        #expect(Self.releaseWithDrive.showsDriveBackup)
        #expect(Self.debug.showsDriveBackup, "Debug is unchanged")
    }

    // MARK: Capture: modes and formats

    @Test("Release offers only the modes capture can record; Debug offers all four")
    func sessionModes() {
        #expect(Self.release.sessionModes == [.singlesMatch])
        #expect(Self.debug.sessionModes == SessionSetup.Mode.allCases)
        #expect(!Self.release.allows(.fullScreen(.capture(SessionSetupDraft(kind: .doublesMatch)))))
        #expect(!Self.release.allows(.fullScreen(.capture(SessionSetupDraft(kind: .servePractice)))))
        #expect(Self.release.allows(.fullScreen(.capture(SessionSetupDraft(kind: .singlesMatch)))))
        #expect(Self.release.allows(.fullScreen(.capture(nil))), "capture without a setup records singles")
    }

    @Test("Release offers only presets and rules capture can score")
    func formats() {
        let presets = FormatPreset.offered.filter { Self.release.offers(FormatChoice(preset: $0)) }
        #expect(presets == [.clubBestOf3, .oneSet])
        #expect(Self.release.offers(FormatChoice(preset: .clubBestOf3, gameScoring: .noAd)))
        #expect(!Self.release.offers(FormatChoice(preset: .clubBestOf3, setEnding: .advantageSet)))
        #expect(!Self.release.offers(FormatChoice(preset: .clubBestOf3, lets: .noLet)))
        #expect(!Self.release.offers(FormatChoice(preset: .practiceSet)))
        #expect(FormatPreset.offered.allSatisfy { Self.debug.offers(FormatChoice(preset: $0)) }, "Debug is unchanged")
    }

    // MARK: The router refuses what is not allowed

    @Test("a Release router refuses every placeholder push, cover, sheet and tab")
    func routerRefuses() {
        let router = AppRouter(availability: Self.release)
        router.push(.profile(.racketVault))
        #expect(router.state.profilePath.isEmpty)
        #expect(router.selectedTab == .home, "a refused push does not switch tabs")
        router.present(.pointReview("s1", .needsReview))
        #expect(router.fullScreenRoute == nil)
        router.present(sheet: .stringBroke("s1", MediaTime(value: 3, timescale: 1)))
        #expect(router.sheet == nil)
        router.select(.insights)
        #expect(router.selectedTab == .home)
        router.show(.push(.insights(.progress)))
        #expect(router.state.insightsPath.isEmpty)
        #expect(router.selectedTab == .home)
    }

    @Test("a Release router still opens every real destination")
    func routerAllowsRealDestinations() {
        let router = AppRouter(availability: Self.release)
        router.push(.sessions(.matchOverview("m1")))
        #expect(router.state.sessionsPath == [.matchOverview("m1")])
        router.present(.replay(ReplayRequest(session: "m1")))
        #expect(router.fullScreenRoute == .replay(ReplayRequest(session: "m1")))
        router.present(sheet: .clipExport("m1", nil))
        #expect(router.sheet == .clipExport("m1", nil))
        router.select(.profile)
        #expect(router.selectedTab == .profile)
    }

    @Test("restored state drops destinations this build cannot show")
    func restorationIsSanitised() {
        var saved = RouterState()
        saved.selectedTab = .insights
        saved.insightsPath = [.progress]
        saved.profilePath = [.settings]
        saved.sessionsPath = [.matchOverview("m1"), .practiceOverview("p1")]
        saved.fullScreen = .compare(nil)
        saved.sheet = .goal(nil)
        let router = AppRouter(state: saved, availability: Self.release)
        #expect(router.selectedTab == .home)
        #expect(router.state.insightsPath.isEmpty)
        #expect(router.state.profilePath.isEmpty)
        #expect(router.state.sessionsPath == [.matchOverview("m1")], "a stack ends before its first unavailable screen")
        #expect(router.fullScreenRoute == nil)
        #expect(router.sheet == nil)
        #expect(AppRouter(state: saved, availability: Self.debug).state == saved, "Debug restores everything")
    }

    // MARK: Deep links

    @Test("Release drops doubles, serve and stroke recording links and Share Pack links",
          arguments: ["jovra://record/doubles", "jovra://record/serve", "jovra://record/stroke", "jovra://share-pack/match-new"])
    func releaseDropsLinks(link: String) async throws {
        let router = AppRouter(availability: Self.release)
        let before = router.state
        let opened = await router.open(try #require(URL(string: link)), sessions: AppRouterTests.library)
        #expect(!opened)
        #expect(router.state == before)
        #expect(await AppRouter(availability: Self.debug).open(try #require(URL(string: link)), sessions: AppRouterTests.library),
                "Debug still opens \(link)")
    }

    @Test("Release keeps singles recording and last-match links")
    func releaseKeepsLinks() async throws {
        let router = AppRouter(availability: Self.release)
        #expect(await router.open(try #require(URL(string: "jovra://record/singles")), sessions: AppRouterTests.library))
        #expect(router.fullScreenRoute == .capture(SessionSetupDraft(kind: .singlesMatch)))
        #expect(await router.open(try #require(URL(string: "jovra://sessions/last-match")), sessions: AppRouterTests.library))
        #expect(router.state.sessionsPath == [.matchOverview("match-new")])
    }

    // MARK: Entry points

    @Test("Home's next steps: Resume stays; Finish reviewing and Back up wait for their screens")
    func homeNextSteps() {
        let steps: [HomeNextStep] = [
            .resume(sessionID: "s1", title: "Match", savedSeconds: 30),
            .finishReviewing(sessionID: "s1", title: "Match", points: 3),
            .backUp(sessionID: "s1", title: "Match", count: 2),
        ]
        #expect(HomeNextStep.visible(steps, in: Self.release).map(\.id) == ["resume.s1"])
        #expect(HomeNextStep.visible(steps, in: Self.debug) == steps)
    }

    @Test("Home's latest session opens practice in Replay until the practice overview is real")
    func latestSession() {
        let practice = HomeNextStep.latestSessionDestination("p1", isMatch: false, availability: Self.release)
        #expect(practice == .fullScreen(.replay(ReplayRequest(session: "p1", point: nil, filter: nil))))
        #expect(HomeNextStep.latestSessionDestination("p1", isMatch: false, availability: Self.debug)
                == .push(.sessions(.practiceOverview("p1"))))
        #expect(HomeNextStep.latestSessionDestination("m1", isMatch: true, availability: Self.release)
                == .push(.sessions(.matchOverview("m1"))))
    }

    @Test("Replay's ••• menu hides Calibration and String broke in Release and keeps Export")
    func replayMenu() {
        let context = ReplayContext(session: "s1", time: ReplayContext.time(sessionMs: 1_000), point: "p1", isSample: false)
        #expect(ReplayToolbarPresenters.available(in: context, availability: Self.release).map(\.id) == ["sessionExport"])
        #expect(ReplayToolbarPresenters.available(in: context, availability: Self.debug).map(\.id)
                == ["calibration", "stringBroke", "sessionExport"])
    }

    @Test("Processing leaves out the Backing up row while Drive is not configured")
    func processingBackupRow() {
        func ids(_ availability: RouteAvailability) -> [String] {
            ProcessingStagePresentation.rows(original: .init(state: .saved), recordingMode: .camera, job: nil, hold: nil,
                                             showsBackup: availability.showsDriveBackup).map(\.id)
        }
        #expect(ids(Self.release) == ["saved", "prepareReplay", "analyze"])
        #expect(ids(Self.releaseWithDrive) == ["saved", "prepareReplay", "analyze", "backup"])
        #expect(ids(Self.debug) == ["saved", "prepareReplay", "analyze", "backup"])
    }
}
