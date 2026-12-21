import XCTest

/// W2-06: capture safety. A camera that is not allowed is a designed state with a way forward (never an
/// endless "Preparing your recording"), and nothing opens over a recording that is running or paused: a
/// deep link waits until the player stops and saves, or is dropped when the player keeps recording.
/// Permissions are injected (`-permissions camera=denied`); Apple's prompt and iOS Settings on a real
/// iPhone are device checks, reported separately.
final class CaptureSafetyUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    // MARK: Camera not allowed

    @MainActor
    func testADeniedCameraShowsTheAccessCardInsteadOfAnEndlessSpinner() throws {
        let app = XCUIApplication.launchJovra {
            $0.demo = .off; $0.appearance = .dark; $0.startRoute = "capture"; $0.permissions = [.camera: .denied]
        }
        let card = try assertCameraCard(app, title: "Camera access is needed to record")
        XCTAssertTrue(card.staticTexts["Turn on Camera for JOVRA in iOS Settings to record. You can still import videos you already have."].exists)
        XCTAssertTrue(app.buttons["capture.cameraAccess.openSettings"].isHittable)
        XCTAssertEqual(app.buttons["capture.cameraAccess.openSettings"].label, "Open iOS Settings")
        attachScreenshot(app, name: "s05-dark-camera-denied")
        assertHitTargets(in: app)
        try auditScreen(app)
        app.buttons["capture.cameraAccess.import"].tap()
        XCTAssertTrue(app.heading("Bring your game in").waitForExistence(timeout: 10), "Import a video opens Import")
        XCTAssertTrue(app.otherElements["tabBar"].exists, "the capture route has closed")
    }

    @MainActor
    func testTheDeniedCardIsReadableInTheLightAppearance() throws {
        let app = XCUIApplication.launchJovra {
            $0.demo = .off; $0.appearance = .light; $0.startRoute = "capture"; $0.permissions = [.camera: .denied]
        }
        _ = try assertCameraCard(app, title: "Camera access is needed to record")
        attachScreenshot(app, name: "s05-light-camera-denied")
        try auditScreen(app)
    }

    @MainActor
    func testTheDeniedCardFitsAndPassesTheAuditAtAX5() throws {
        let app = XCUIApplication.launchJovra(contentSize: .accessibility5) {
            $0.demo = .off; $0.appearance = .dark; $0.startRoute = "capture"; $0.permissions = [.camera: .denied]
        }
        _ = try assertCameraCard(app, title: "Camera access is needed to record")
        attachScreenshot(app, name: "s05-ax5-camera-denied")
        try auditScreen(app)
        let settings = app.buttons["capture.cameraAccess.openSettings"]
        for _ in 0..<6 where !settings.isHittable { app.swipeUp() }
        XCTAssertTrue(settings.isHittable, "Open iOS Settings is reachable at AX5")
        XCTAssertTrue(app.buttons["capture.cameraAccess.import"].exists)
        attachScreenshot(app, name: "s05-ax5-camera-denied-actions")
        assertHitTargets(in: app)
        try auditScreen(app)
    }

    @MainActor
    func testARestrictedCameraOffersOnlyImport() throws {
        let app = XCUIApplication.launchJovra {
            $0.demo = .off; $0.appearance = .dark; $0.startRoute = "capture"; $0.permissions = [.camera: .restricted]
        }
        let card = try assertCameraCard(app, title: "Camera access is restricted on this iPhone")
        XCTAssertTrue(card.staticTexts.matching(NSPredicate(format: "label CONTAINS 'You can still import videos you already have.'")).firstMatch.exists)
        XCTAssertFalse(app.buttons["capture.cameraAccess.openSettings"].exists, "iOS Settings cannot lift a restriction")
        XCTAssertTrue(app.buttons["capture.cameraAccess.import"].isHittable)
        attachScreenshot(app, name: "s05-dark-camera-restricted")
        assertHitTargets(in: app)
        try auditScreen(app)
    }

    @MainActor
    func testOpenIOSSettingsHandsOverToTheSettingsApp() throws {
        let app = XCUIApplication.launchJovra {
            $0.demo = .off; $0.startRoute = "capture"; $0.permissions = [.camera: .denied]
        }
        _ = try assertCameraCard(app, title: "Camera access is needed to record")
        app.buttons["capture.cameraAccess.openSettings"].tap()
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 15), "the system's own Settings app opens")
        app.activate()
        XCTAssertTrue(app.descendants(matching: .any)["capture.cameraAccess"].waitForExistence(timeout: 10),
                      "back from Settings with the camera still off, the card is still there")
    }

    // MARK: A live recording is never left behind

    @MainActor
    func testADeepLinkDuringRecordingWaitsForStopAndSave() throws {
        let title = "W2-06 link " + UUID().uuidString.prefix(6)
        let app = XCUIApplication.launchJovra {
            $0.demo = .off; $0.appearance = .dark
            // Fake permissions: the camera allowed and the microphone refused. Recording never waits on sound.
            $0.permissions = [.camera: .authorized, .microphone: .denied]
        }
        app.startSinglesCapture(sessionName: title)
        try startRecording(app)
        waitForSavedThrough(app, seconds: 2)

        // Keep recording: the link is dropped and the recording goes on.
        let link = try XCTUnwrap(URL(string: "jovra://sessions/last-match"))
        openLink(link)
        try answerHeldSheet(app, with: "capture.held.keepRecording", screenshot: "s06-dark-held-link")
        XCTAssertTrue(app.buttons["capture.stop"].waitForExistence(timeout: 10), "still on the recording")
        XCTAssertFalse(app.otherElements["tabBar"].exists)
        let saved = savedSeconds(app)
        waitForSavedThrough(app, seconds: saved + 2)
        XCTAssertTrue(app.descendants(matching: .any)["capture.recPill"].label.hasPrefix("Recording, "), "the recording kept going")

        // Stop and save: the recording is saved, then the link opens.
        openLink(link)
        try answerHeldSheet(app, with: "capture.held.stopAndSave", screenshot: nil)
        XCTAssertTrue(app.otherElements["tabBar"].waitForExistence(timeout: 30), "the held link opens after the save")
        XCTAssertTrue(app.buttons["tab.sessions"].isSelected, "the link's destination, the Sessions tab")
        if !app.heading("Your sessions").exists { app.buttons["tab.sessions"].tap() }
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.session.' AND label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the recording was saved before the link opened")
    }

    @MainActor
    func testTheHeldLinkSheetPassesTheAuditAtAX5WhilePaused() throws {
        let app = XCUIApplication.launchJovra(contentSize: .accessibility5) {
            $0.demo = .off; $0.appearance = .dark; $0.startRoute = "capture"
        }
        try startRecording(app)
        waitForSavedThrough(app, seconds: 2)
        app.buttons["capture.pause"].tap()
        XCTAssertTrue(app.buttons["capture.resume"].waitForExistence(timeout: 30))
        openLink(try XCTUnwrap(URL(string: "jovra://record/singles")))
        let sheet = try waitForHeldSheet(app)
        attachScreenshot(app, name: "s06-ax5-held-link-paused")
        try auditScreen(app, scrollAnchor: "capture.heldSheet.title")
        XCTAssertTrue(sheet.exists)
        let keep = app.buttons["capture.held.keepRecording"]
        for _ in 0..<6 where !keep.isHittable { app.swipeUp() }
        XCTAssertGreaterThanOrEqual(keep.frame.height, 44)
        keep.tap()
        XCTAssertTrue(app.buttons["capture.resume"].waitForExistence(timeout: 10), "the paused recording is still here")
        stopAndSave(app)
    }

    // MARK: Helpers

    /// Delivers a link to the running app as the system does. (`XCUIApplication.open(_:)` terminates and
    /// relaunches the app on this toolchain, which would test recovery, not a link during a recording.)
    @MainActor
    private func openLink(_ url: URL) {
        XCUIDevice.shared.system.open(url)
    }

    /// The card is on screen in place of the spinner, and recording cannot start.
    @MainActor
    private func assertCameraCard(_ app: XCUIApplication, title: String) throws -> XCUIElement {
        let card = app.descendants(matching: .any)["capture.cameraAccess"]
        XCTAssertTrue(card.waitForExistence(timeout: 15), "the camera-access card replaces the spinner")
        XCTAssertTrue(card.staticTexts[title].exists, title)
        XCTAssertFalse(app.staticTexts["Preparing your recording"].exists, "no endless spinner")
        XCTAssertFalse(app.activityIndicators.firstMatch.exists, "no endless spinner")
        XCTAssertFalse(app.buttons["capture.start"].exists, "nothing records without the camera")
        XCTAssertTrue(app.buttons["capture.cameraAccess.import"].exists)
        XCTAssertEqual(app.buttons["capture.cameraAccess.import"].label, "Import a video")
        Thread.sleep(forTimeInterval: 2)
        XCTAssertFalse(app.activityIndicators.firstMatch.exists, "the card stays; nothing starts preparing again")
        return card
    }

    @MainActor
    private func waitForHeldSheet(_ app: XCUIApplication) throws -> XCUIElement {
        let title = app.staticTexts["capture.heldSheet.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 15), "the link waits for the player's answer")
        XCTAssertEqual(title.label, "Finish this recording first?")
        XCTAssertFalse(app.otherElements["tabBar"].exists, "nothing opened over the recording")
        waitForSheetToSettle()
        return title
    }

    @MainActor
    private func answerHeldSheet(_ app: XCUIApplication, with answer: String, screenshot: String?) throws {
        // Opening a link can send the app through the background, which pauses the recording as an
        // interruption; that question comes first and the held link is asked about next.
        let interruption = app.buttons["capture.interruption.resume"]
        if interruption.waitForExistence(timeout: 3) { waitForSheetToSettle(); interruption.tap() }
        _ = try waitForHeldSheet(app)
        if let screenshot {
            attachScreenshot(app, name: screenshot)
            assertHitTargets(in: app)
            try auditScreen(app, scrollAnchor: "capture.heldSheet.title")
        }
        let button = app.buttons[answer]
        XCTAssertTrue(button.isHittable)
        button.tap()
        XCTAssertTrue(app.staticTexts["capture.heldSheet.title"].waitForNonExistence(timeout: 10))
    }

    @MainActor
    private func startRecording(_ app: XCUIApplication) throws {
        let start = app.buttons["capture.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        let ready = NSPredicate(format: "enabled == true")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: start)], timeout: 15), .completed)
        start.tap()
        XCTAssertTrue(app.buttons["capture.stop"].waitForExistence(timeout: 15))
    }

    @MainActor
    private func stopAndSave(_ app: XCUIApplication) {
        let stop = app.buttons["capture.stop"]
        for _ in 0..<4 where !stop.isHittable { app.swipeUp() }
        stop.tap()
        let confirm = app.buttons["capture.confirmStop"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        waitForSheetToSettle()
        for _ in 0..<4 where !confirm.isHittable { app.swipeUp() }
        confirm.tap()
        XCTAssertTrue(app.staticTexts["capture.saved"].waitForExistence(timeout: 20))
    }

    @MainActor
    private func waitForSavedThrough(_ app: XCUIApplication, seconds: Int) {
        let saved = app.staticTexts["capture.confirmedTime"]
        let enough = NSPredicate { _, _ in
            saved.exists && (saved.label.split(separator: ":").last.flatMap { Int($0) } ?? 0) >= seconds
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: enough, object: nil)], timeout: 30), .completed,
                       "saved through \(seconds) s")
    }

    @MainActor
    private func savedSeconds(_ app: XCUIApplication) -> Int {
        let saved = app.staticTexts["capture.confirmedTime"]
        guard saved.exists else { return 0 }
        return saved.label.split(separator: ":").last.flatMap { Int($0) } ?? 0
    }

    /// A sheet's presentation animation moves and scales its text; audits and screenshots wait for it to end.
    private func waitForSheetToSettle() { Thread.sleep(forTimeInterval: 1.2) }
}
