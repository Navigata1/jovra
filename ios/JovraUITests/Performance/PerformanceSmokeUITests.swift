import XCTest

/// T62 performance smoke, the halves that need the whole app: cold launch (XCTApplicationLaunchMetric) and scrolling
/// a 200-session library (hitch time ratio, recorded by XCTest on a device only). XCTest records each metric in the
/// result bundle; scripts/ios/perf-check.py reads them there and fails the run when one breaks its fixed threshold
/// in ios/JovraTests/Performance/performance-thresholds.json (scripts/ios/perf-smoke.sh runs both).
final class PerformanceSmokeUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// Launch to the first frame of Home with an onboarded profile and the library saved on the device, the launch
    /// a returning player makes. One warm-up launch plus five measured ones; each starts a new process.
    @MainActor
    func testColdLaunch() {
        let app = XCUIApplication.jovra { $0.appearance = .light }
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        measure(metrics: [XCTApplicationLaunchMetric()], options: options) {
            app.launch()
        }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "the measured launch reached the foreground")
        XCTAssertTrue(app.otherElements["tabBar"].waitForExistence(timeout: 10), "the launch opened the shell")
    }

    /// Four fast flicks down the 200-session library per iteration, measured through deceleration; the list then
    /// returns to the top unmeasured so every iteration scrolls the same cards. XCTest records the hitch time ratio
    /// only on a device: on a simulator this run records the deceleration duration and perf-check.py reports the
    /// ratio as device-pending.
    @MainActor
    func testScrollingTheLibraryOf200Sessions() {
        let app = XCUIApplication.launchJovra {
            $0.appearance = .light; $0.library = .library200; $0.startRoute = "sessions"
        }
        XCTAssertTrue(app.heading("Your sessions").waitForExistence(timeout: 30))
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.session.'"))
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 30), "the 200-session library lists its cards")
        let list = app.scrollViews.firstMatch
        XCTAssertTrue(list.exists)
        attachScreenshot(app, name: "library200-top")

        // Flicks from screen coordinates, not swipes on the list element. Each synthesized flick still snapshots the
        // app (about 8 s per flick on the simulator with 200 cards), which is time outside the measured scrolling.
        let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        func flick(down: Bool) {
            let (from, to) = down ? (lower, upper) : (upper, lower)
            from.press(forDuration: 0.01, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0)
        }
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        options.invocationOptions = [.manuallyStop]
        // The scroll-deceleration signpost metric reports the hitch time ratio within the scroll animations only, so
        // the time spent synthesizing flicks does not dilute it (a whole-interval hitch metric would).
        measure(metrics: [XCTOSSignpostMetric.scrollDecelerationMetric], options: options) {
            for _ in 0..<4 { flick(down: true) }
            // Let the last flick decelerate inside the measured interval.
            Thread.sleep(forTimeInterval: 2.5)
            stopMeasuring()
            for _ in 0..<6 { flick(down: false) }
            Thread.sleep(forTimeInterval: 2.5)
        }
        for _ in 0..<4 { flick(down: true) }
        attachScreenshot(app, name: "library200-scrolled")
        XCTAssertTrue(cards.firstMatch.exists, "cards are still listed after the scrolls")
    }
}
