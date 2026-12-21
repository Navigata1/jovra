import Foundation
import Testing
@testable import Jovra

/// W2-06: nothing takes the player away from a recording that is running or paused. Destinations asked
/// for meanwhile (a deep link, the launch harness, another feature) are held until the player stops and
/// saves, which opens them in order, or keeps recording, which drops them.
@MainActor
@Suite("App router with a live recording")
struct AppRouterLiveRecordingTests {
    private static func recordingRouter() -> AppRouter {
        let router = AppRouter(selectedTab: .record)
        router.present(.capture(nil))
        router.setRecordingLive(true)
        return router
    }

    @Test("a deep link during a live recording is held: the capture route stays and nothing else changes")
    func deepLinkIsHeld() async throws {
        let router = Self.recordingRouter()
        let before = router.state
        let opened = await router.open(try #require(URL(string: "jovra://sessions/last-match")), sessions: AppRouterTests.library)
        #expect(opened, "the link is accepted, only deferred")
        #expect(router.state == before)
        #expect(router.fullScreenRoute == .capture(nil))
        #expect(router.heldDestinations == [.push(.sessions(.matchOverview("match-new")))])
    }

    @Test("every way of navigating is held while the recording is live",
          arguments: [AppDestination.tab(.home), .push(.profile(.settings)), .sheet(.players), .fullScreen(.replay(ReplayRequest(session: "match-new"))),
                      .fullScreen(.capture(SessionSetupDraft(kind: .singlesMatch))), .preShell(.welcome)])
    func everyNavigationIsHeld(destination: AppDestination) {
        let router = Self.recordingRouter()
        let before = router.state
        router.show(destination)
        #expect(router.state == before)
        #expect(router.heldDestinations == [destination])
    }

    @Test("direct presents, pushes and tab selection are held too")
    func directCallsAreHeld() {
        let router = Self.recordingRouter()
        let before = router.state
        router.present(.processing("match-new"))
        router.present(sheet: .trash)
        router.push(.insights(.progress))
        router.select(.home)
        #expect(router.state == before)
        #expect(router.heldDestinations == [.fullScreen(.processing("match-new")), .sheet(.trash),
                                            .push(.insights(.progress)), .tab(.home)])
    }

    @Test("Stop and save opens what was held, in order, and the recording no longer holds anything")
    func releaseOpensHeldDestinations() async throws {
        let router = Self.recordingRouter()
        await router.open(try #require(URL(string: "jovra://share-pack/practice-newest")), sessions: AppRouterTests.library)
        router.releaseHeldDestinations()
        #expect(!router.isRecordingLive)
        #expect(router.heldDestinations.isEmpty)
        #expect(router.fullScreenRoute == nil)
        #expect(router.state.sessionsPath == [.practiceOverview("practice-newest")])
        #expect(router.sheet == .sharePack("practice-newest"))
    }

    @Test("Keep recording drops what was held; the recording stays protected")
    func dropKeepsTheRecording() {
        let router = Self.recordingRouter()
        router.show(.tab(.home))
        router.dropHeldDestinations()
        #expect(router.heldDestinations.isEmpty)
        #expect(router.isRecordingLive)
        #expect(router.fullScreenRoute == .capture(nil))
        router.show(.tab(.home))
        #expect(router.heldDestinations == [.tab(.home)], "a later link is held again")
    }

    @Test("once the recording is no longer live, navigation works as before")
    func notLiveNavigates() {
        let router = Self.recordingRouter()
        router.setRecordingLive(false)
        router.show(.tab(.home))
        #expect(router.heldDestinations.isEmpty)
        #expect(router.fullScreenRoute == nil)
        #expect(router.selectedTab == .home)
    }

    @Test("closing the capture route ends the protection and drops anything held")
    func dismissEndsProtection() {
        let router = Self.recordingRouter()
        router.show(.tab(.home))
        router.dismissFullScreen()
        #expect(!router.isRecordingLive)
        #expect(router.heldDestinations.isEmpty)
        router.show(.tab(.sessions))
        #expect(router.selectedTab == .sessions)
    }

    @Test("a refused (unavailable) destination is refused, not held")
    func unavailableIsNotHeld() throws {
        let release = RouteAvailability(showsPlaceholders: false, isDriveConfigured: false)
        let router = AppRouter(selectedTab: .record, availability: release)
        router.present(.capture(nil))
        router.setRecordingLive(true)
        let hidden = try #require(AppDestination.catalog.first { !release.allows($0) })
        router.show(hidden)
        #expect(router.heldDestinations.isEmpty)
    }
}
