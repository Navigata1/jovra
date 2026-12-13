import XCTest

/// T21: session setup (S04) end to end on the simulator: the chosen setup reaches the capture route, an
/// invalid doubles order is blocked, only fixture presets are offered, the microphone consequence, low
/// space, the slots' empty states, the remembered setup after relaunch, a format capture cannot score
/// is never replaced, and the accessibility audit of the screen in light, dark and AX5 (the sheets are
/// audited at every scroll position in `SessionSetupSheetAuditUITests`).
final class SessionSetupUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(appearance: LaunchConfiguration.Appearance = .light, contentSize: ContentSize? = nil,
                        environment: [String: String] = [:], library: LaunchConfiguration.Library = .fresh) -> XCUIApplication {
        let app = XCUIApplication.jovra(contentSize: contentSize) {
            $0.appearance = appearance
            $0.demo = .off
            $0.library = library
            $0.startRoute = "record"
        }
        for (key, value) in environment { app.launchEnvironment[key] = value }
        app.launch()
        XCTAssertTrue(app.heading("Set up your session").waitForExistence(timeout: 8))
        return app
    }

    @MainActor
    private func tap(_ option: String, in field: String, _ app: XCUIApplication) {
        let group = app.descendants(matching: .any).matching(identifier: field).firstMatch
        let sheet = app.otherElements["sheet.container"]
        app.reveal(group.buttons[option], in: sheet.exists ? sheet.scrollViews.firstMatch : nil)
        group.buttons[option].tap()
    }

    /// Taps the switch itself (trailing), not the row's words.
    @MainActor
    private func flip(_ toggle: XCUIElement) {
        let before = toggle.value as? String
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        let changed = NSPredicate(format: "value != %@", before ?? "")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: changed, evaluatedWith: toggle)], timeout: 3), .completed)
    }

    @MainActor
    private func routePayload(_ app: XCUIApplication) throws -> [String: Any] {
        let probe = app.descendants(matching: .any).matching(identifier: "route.payload").firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 8), "the capture route is presented")
        let json = try XCTUnwrap(probe.value as? String)
        let route = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let capture = try XCTUnwrap(route["capture"] as? [String: Any], "the presented route is capture: \(json)")
        return try XCTUnwrap(capture["_0"] as? [String: Any], "capture carries a setup: \(json)")
    }

    // MARK: Acceptance

    @MainActor
    func testReplacingRememberedNamesAndTitleAfterRelaunch() throws {
        let oldName = "Returning Tournament Player"
        let oldOpponent = "Returning Tournament Opponent"
        let oldTitle = "Evening tournament match on the eastern baseline court"
        let title = "Final " + UUID().uuidString.prefix(8)
        var app = launch(environment: ["JOVRA_ROUTE_PROBE": "1"], library: .relaunchable)
        app.buttons["record.mode.singlesMatch"].tap()
        app.fillPlayers(["me": oldName, "opponent": oldOpponent], sessionName: oldTitle)
        app.finishSheet()
        app.terminate()
        // Keep the recording across launches without inheriting another test's recovery sheet.
        app = launch(environment: ["JOVRA_ROUTE_PROBE": "1", "JOVRA_SETUP_RESET": "0"], library: .relaunch)
        XCTAssertTrue(app.heading("Set up your session").waitForExistence(timeout: 8))

        let players = app.buttons["record.players"]
        app.reveal(players)
        players.tap()
        let sheet = app.otherElements["sheet.container"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        for (id, expected) in [("players.me.name", oldName), ("players.opponent.name", oldOpponent),
                               ("players.sessionName", oldTitle)] {
            let field = app.textFields[id]
            app.reveal(field, in: sheet.scrollViews.firstMatch)
            XCTAssertEqual(field.value as? String, expected, id)
        }
        app.finishSheet()
        app.fillPlayers(["me": "Mia", "opponent": "Lee"], sessionName: title)
        app.finishSheet()
        app.terminate()
        app.launch()
        XCTAssertTrue(app.heading("Set up your session").waitForExistence(timeout: 8))
        let check = app.buttons["record.checkCameraPosition"]
        app.reveal(check)
        check.tap()
        let setup = try XCTUnwrap(try routePayload(app)["sessionSetup"] as? [String: Any])
        XCTAssertEqual((setup["me"] as? [String: Any])?["name"] as? String, "Mia")
        XCTAssertEqual((setup["opponent"] as? [String: Any])?["name"] as? String, "Lee")
        XCTAssertEqual(setup["sessionName"] as? String, title)

        XCTAssertTrue(app.buttons["capture.start"].waitForExistence(timeout: 10))
        app.buttons["capture.start"].tap()
        let confirmed = app.staticTexts["capture.confirmedTime"]
        XCTAssertTrue(confirmed.waitForExistence(timeout: 12))
        let mediaSaved = NSPredicate { _, _ in
            let seconds = confirmed.label.split(separator: ":").last.flatMap { Int($0) }
            return (seconds ?? 0) >= 2
        }
        let savedTime = XCTNSPredicateExpectation(predicate: mediaSaved, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [savedTime], timeout: 12), .completed)
        app.buttons["capture.stop"].tap()
        app.buttons.matching(identifier: "capture.confirmStop").firstMatch.tap()
        XCTAssertTrue(app.staticTexts["capture.saved"].waitForExistence(timeout: 20))
        app.terminate()
        app.launch()
        app.buttons["tab.sessions"].tap()
        openSavedSession(named: title, in: app)
    }

    @MainActor
    func testCheckCameraPositionPresentsCaptureWhosePayloadIsTheChosenSetup() throws {
        let app = launch(environment: ["JOVRA_ROUTE_PROBE": "1"])
        app.buttons["record.mode.singlesMatch"].tap()
        app.fillPlayers(["me": "Jon", "opponent": "Alex"], sessionName: "Probe match")
        tap("Left", in: "players.opponent.hand", app)
        tap("One-handed", in: "players.opponent.backhand", app)
        tap("Alex", in: "players.firstServer", app)
        tap("Far end", in: "players.startingEnd", app)
        app.finishSheet()

        app.reveal(app.buttons["record.scoring"]); app.buttons["record.scoring"].tap()
        let preset = app.buttons["format.preset.noAdMatchTiebreak"]
        app.reveal(preset, in: app.otherElements["sheet.container"].scrollViews.firstMatch)
        preset.tap()
        tap("No lets", in: "format.lets", app)
        tap("Deuce court", in: "format.decidingSide", app)
        app.finishSheet()
        XCTAssertEqual(app.buttons["record.scoring"].value as? String, "Best of 3 · No-Ad · 10-point match tie-break for the third set · No lets")

        app.reveal(app.buttons["record.camera"]); app.buttons["record.camera"].tap()
        let fixture = app.buttons["camera.format.720p30.fixture"]
        XCTAssertTrue(fixture.waitForExistence(timeout: 5))
        fixture.tap()
        app.finishSheet()

        let microphone = app.switches["record.microphone"]
        app.reveal(microphone)
        if (microphone.value as? String) == "1" { flip(microphone) }

        let check = app.buttons["record.checkCameraPosition"]
        app.reveal(check)
        check.tap()
        let draft = try routePayload(app)
        XCTAssertEqual(draft["kind"] as? String, "singlesMatch")
        let setup = try XCTUnwrap(draft["sessionSetup"] as? [String: Any])
        XCTAssertEqual(setup["mode"] as? String, "singlesMatch")
        XCTAssertEqual(setup["sessionName"] as? String, "Probe match")
        XCTAssertEqual((setup["me"] as? [String: Any])?["name"] as? String, "Jon")
        let opponent = try XCTUnwrap(setup["opponent"] as? [String: Any])
        XCTAssertEqual(opponent["name"] as? String, "Alex")
        XCTAssertEqual(opponent["handedness"] as? String, "left")
        XCTAssertEqual(opponent["backhand"] as? String, "oneHanded")
        XCTAssertEqual(setup["firstServer"] as? String, "opponent")
        XCTAssertEqual(setup["myTeamStartsNear"] as? Bool, false)
        XCTAssertEqual(setup["noAdDecidingSide"] as? String, "deuce")
        let format = try XCTUnwrap(setup["format"] as? [String: Any])
        XCTAssertEqual(format["preset"] as? String, "noAdMatchTiebreak")
        XCTAssertEqual(format["lets"] as? String, "noLet")
        XCTAssertEqual(setup["cameraFormatID"] as? String, "720p30.fixture")
        XCTAssertEqual(setup["microphoneOn"] as? Bool, false)
        XCTAssertNil(draft["captureChoices"], "today's capture screen cannot record this format, so it is not offered a substitute")
    }

    @MainActor
    func testAnInvalidDoublesOrderIsBlockedWithAnExplanationAndAValidOneIsPresented() throws {
        let app = launch(environment: ["JOVRA_ROUTE_PROBE": "1"])
        app.buttons["record.mode.doublesMatch"].tap()
        app.fillPlayers(["me": "Jon", "partner": "Sam", "opponent": "Alex", "opponentPartner": "Lee"])
        tap("Sam", in: "players.order.1.second", app)
        let problem = app.descendants(matching: .any).matching(identifier: "players.order.1.problem").firstMatch
        XCTAssertTrue(problem.waitForExistence(timeout: 5))
        XCTAssertTrue(problem.label.contains("the second server must come from the other team"), problem.label)
        attachScreenshot(app, name: "t21-light-doubles-invalid-order")
        XCTAssertFalse(app.buttons["sheet.done"].isEnabled, "Done waits for a valid order")
        app.buttons["sheet.close"].tap()
        let problems = app.descendants(matching: .any).matching(identifier: "record.problems").firstMatch
        app.reveal(problems)
        XCTAssertTrue(problems.label.contains("must come from the other team"))
        let check = app.buttons["record.checkCameraPosition"]
        app.reveal(check)
        XCTAssertFalse(check.isEnabled, "an invalid order blocks recording")

        app.reveal(app.buttons["record.players"]); app.buttons["record.players"].tap()
        tap("Alex", in: "players.order.1.second", app)
        tap("Lee", in: "players.order.1.receiverB", app)
        XCTAssertFalse(problem.exists)
        let add = app.buttons["players.order.add"]
        app.reveal(add, in: app.otherElements["sheet.container"].scrollViews.firstMatch)
        add.tap()
        tap("Lee", in: "players.order.2.first", app)
        tap("Sam", in: "players.order.2.second", app)
        app.finishSheet()
        app.reveal(check)
        XCTAssertTrue(check.isEnabled)
        check.tap()
        let draft = try routePayload(app)
        XCTAssertEqual(draft["kind"] as? String, "doublesMatch")
        let setup = try XCTUnwrap(draft["sessionSetup"] as? [String: Any])
        let orders = try XCTUnwrap(setup["doublesOrders"] as? [[String: Any]])
        XCTAssertEqual(orders.count, 2, "one order per set")
        XCTAssertEqual(orders[0]["firstServer"] as? String, "me")
        XCTAssertEqual(orders[0]["secondServer"] as? String, "opponent")
        XCTAssertEqual(orders[0]["deuceReceiverB"] as? String, "opponentPartner")
        XCTAssertEqual(orders[1]["firstServer"] as? String, "opponentPartner")
        XCTAssertEqual(orders[1]["secondServer"] as? String, "partner")
    }

    /// Review round 1: Best of 5 cannot be scored by today's capture screen. Capture says so; it never
    /// opens its own singles form with Best of 3 and blank names.
    @MainActor
    func testAFormatCaptureCannotScoreShowsWhyAndIsNeverReplacedWithBestOfThree() throws {
        let app = launch()
        app.buttons["record.mode.singlesMatch"].tap()
        app.fillPlayers(["me": "Jon", "opponent": "Alex"])
        app.finishSheet()
        app.reveal(app.buttons["record.scoring"]); app.buttons["record.scoring"].tap()
        let preset = app.buttons["format.preset.bestOf5"]
        app.reveal(preset, in: app.otherElements["sheet.container"].scrollViews.firstMatch)
        preset.tap()
        app.finishSheet()
        let check = app.buttons["record.checkCameraPosition"]
        app.reveal(check)
        XCTAssertTrue(check.isEnabled, "the setup itself is complete")
        check.tap()
        let card = app.descendants(matching: .any).matching(identifier: "capture.formatUnavailable").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8), "capture explains that this format cannot be recorded yet")
        XCTAssertTrue(app.staticTexts["This match format cannot be recorded yet"].exists)
        XCTAssertFalse(app.buttons["capture.prepare"].exists, "no form to record another format")
        XCTAssertFalse(app.textFields["capture.setup.title"].exists)
        XCTAssertFalse(app.staticTexts["Best of three sets"].exists, "Best of 3 is never substituted")
        attachScreenshot(app, name: "t21-light-capture-format-unavailable")
        try auditScreen(app)
    }

    @MainActor
    func testTheSimulatorOffersOnlyTheFixturePresetAndMicrophoneOffStatesItsConsequence() throws {
        let app = launch()
        let camera = app.buttons["record.camera"]
        app.reveal(camera)
        XCTAssertTrue((camera.value as? String)?.hasPrefix("720p · 30 fps, Simulator fixture camera") == true, "\(camera.value ?? "")")
        camera.tap()
        let sheet = app.otherElements["sheet.container"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        let formats = sheet.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'camera.format.'"))
        XCTAssertEqual(formats.count, 1, "only the fixture clip's own format is listed")
        XCTAssertEqual(formats.firstMatch.identifier, "camera.format.720p30.fixture")
        XCTAssertEqual(formats.firstMatch.label, "720p · 30 fps")
        app.finishSheet()

        let microphone = app.switches["record.microphone"]
        app.reveal(microphone)
        flip(microphone)
        XCTAssertEqual(microphone.value as? String, "0")
        XCTAssertEqual(app.staticTexts["record.microphone.detail"].label, "Off: rally detection unavailable; video still records")
        attachScreenshot(app, name: "t21-light-microphone-off")
    }

    @MainActor
    func testInjectedLowFreeSpaceShowsAWarningChip() throws {
        let app = launch(environment: ["JOVRA_DEVICE_BUDGET": "lowStorage"])
        let storage = app.descendants(matching: .any).matching(identifier: "record.preflight.storage").firstMatch
        app.reveal(storage)
        let value = try XCTUnwrap(storage.value as? String)
        XCTAssertTrue(value.hasPrefix("Room for about 22m"), value)
        XCTAssertTrue(value.hasSuffix("warning"), value)
        XCTAssertTrue((app.buttons["record.camera"].value as? String)?.contains("Not enough space for 1h. About 22m fits.") == true)
        attachScreenshot(app, name: "t21-light-low-space")
        let roomy = launch(environment: ["JOVRA_DEVICE_BUDGET": "roomy"])
        let chip = roomy.descendants(matching: .any).matching(identifier: "record.preflight.storage").firstMatch
        roomy.reveal(chip)
        XCTAssertTrue((chip.value as? String)?.hasPrefix("Storage ready") == true)
    }

    @MainActor
    func testTheConsentAndGearSlotsRenderTheirEmptyStates() {
        let app = launch()
        let gear = app.buttons["record.slot.gear"]
        app.reveal(gear)
        XCTAssertEqual(gear.label, "Gear")
        XCTAssertEqual(gear.value as? String, "Add your racket, Optional")
        let consent = app.descendants(matching: .any).matching(identifier: "record.slot.consent").firstMatch
        app.reveal(consent)
        XCTAssertEqual(consent.label, "Recording consent")
        XCTAssertTrue((consent.value as? String)?.hasPrefix("Not set") == true)
    }

    @MainActor
    func testTheLastSetupIsRestoredAfterRelaunch() {
        let app = launch()
        app.buttons["record.mode.servePractice"].tap()
        app.fillPlayers(["me": "Jon"])
        app.finishSheet()
        let microphone = app.switches["record.microphone"]
        app.reveal(microphone)
        flip(microphone)
        app.terminate()

        app.launchEnvironment["JOVRA_SETUP_RESET"] = "0"
        app.launch()
        XCTAssertTrue(app.heading("Set up your session").waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["record.mode.servePractice"].isSelected, "the remembered mode is selected")
        XCTAssertFalse(app.buttons["record.mode.singlesMatch"].isSelected)
        app.reveal(app.buttons["record.players"])
        XCTAssertEqual(app.buttons["record.players"].value as? String, "Jon")
        app.reveal(app.switches["record.microphone"])
        XCTAssertEqual(app.switches["record.microphone"].value as? String, "0")
    }

    // MARK: Accessibility and evidence (light, dark, AX5)

    @MainActor
    func testSetupScreenPassesTheAuditInLight() throws { try auditSetupScreen(.light, nil, "light") }

    @MainActor
    func testSetupScreenPassesTheAuditInDark() throws { try auditSetupScreen(.dark, nil, "dark") }

    @MainActor
    func testSetupScreenPassesTheAuditAtAX5() throws { try auditSetupScreen(.light, .accessibility5, "ax5") }

    /// The whole scrolling setup screen at every scroll step, singles with names filled in; then a
    /// screenshot of the stroke-practice variant (camera angle row, no scoring row).
    @MainActor
    private func auditSetupScreen(_ appearance: LaunchConfiguration.Appearance, _ size: ContentSize?, _ variant: String) throws {
        let app = launch(appearance: appearance, contentSize: size)
        app.fillPlayers(["me": "Jon", "opponent": "Alex"])
        tap("Right", in: "players.me.hand", app)
        tap("Left", in: "players.opponent.hand", app)
        app.finishSheet()
        for _ in 0..<6 { app.scrollViews.firstMatch.swipeDown(velocity: .fast) }
        attachScreenshot(app, name: "s04-\(variant)-setup")
        assertHitTargets(in: app)
        try auditScreen(app)
        app.scrollViews.firstMatch.swipeUp(velocity: .slow)
        app.scrollViews.firstMatch.swipeUp(velocity: .slow)
        attachScreenshot(app, name: "t21-\(variant)-setup-lower")

        for _ in 0..<6 { app.scrollViews.firstMatch.swipeDown(velocity: .fast) }
        app.buttons["record.mode.strokePractice"].tap()
        XCTAssertFalse(app.buttons["record.scoring"].exists, "practice has no scoring row")
        let angle = app.descendants(matching: .any).matching(identifier: "record.cameraAngle").firstMatch
        app.reveal(angle)
        attachScreenshot(app, name: "t21-\(variant)-stroke-practice")
    }
}
