import XCTest

/// Runtime controls for the iPad transport and its presenting-sheet state.
final class ReplayAdaptiveUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
    }

    override func tearDown() async throws {
        let restored = await MainActor.run {
            let app = XCUIApplication()
            XCUIDevice.shared.orientation = .portrait
            if app.state != .runningForeground { app.activate() }
            let portrait = NSPredicate { _, _ in app.frame.width < app.frame.height }
            let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: portrait, object: nil)], timeout: 10)
            let frame = app.frame
            app.terminate()
            return (result == .completed, frame.width, frame.height)
        }
        XCTAssertTrue(restored.0, "The phone must render portrait before handing it back")
        XCTAssertLessThan(restored.1, restored.2)
    }

    @MainActor
    func testTransportControlsRemainReachableAtAX5AndCompactHeight() throws {
        let app = try openRecording(contentSize: .accessibility5)
        try verifyTransport(app, orientation: "portrait")
        reveal(app.buttons["replay.frame.next"], in: app); app.buttons["replay.frame.next"].tap()
        assertFrame(1, in: app)
        reveal(app.buttons["replay.frame.previous"], in: app); app.buttons["replay.frame.previous"].tap()
        assertFrame(0, in: app)
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCUIDevice.shared.orientation = .landscapeLeft
            let landscape = NSPredicate { _, _ in app.frame.width > app.frame.height }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: landscape, object: nil)], timeout: 10), .completed)
            try verifyTransport(app, orientation: "landscape")
        }
    }

    @MainActor
    func testCompletedExportDismissalPreservesLiveReplayState() throws {
        let app = try openRecording()
        app.buttons["replay.frame.next"].tap()
        assertFrame(1, in: app)
        replace(app.textFields["review.startMs"], with: "500", in: app)
        replace(app.textFields["review.endMs"], with: "1500", in: app)
        reveal(app.buttons["review.add.A"], in: app); app.buttons["review.add.A"].tap()
        let point = app.buttons["review.point.1"]
        XCTAssertTrue(point.waitForExistence(timeout: 10)); reveal(point, in: app); point.tap()
        XCTAssertEqual(point.value as? String, "Selected")
        let score = app.staticTexts["review.scoreBefore"].label
        replace(app.textFields["review.startMs"], with: "1000", in: app)
        replace(app.textFields["review.endMs"], with: "2000", in: app)
        reveal(app.buttons["replay.export"], in: app); app.buttons["replay.export"].tap()
        XCTAssertTrue(app.textFields["export.from"].waitForExistence(timeout: 15))
        replace(app.textFields["export.from"], with: "0", in: app)
        replace(app.textFields["export.to"], with: "1000", in: app)
        reveal(app.buttons["export.create"], in: app); app.buttons["export.create"].tap()
        XCTAssertTrue(app.staticTexts["export.done"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["export.share"].isEnabled)
        app.buttons["sheet.close"].tap()
        XCTAssertTrue(app.scrollViews["replay.scroll"].waitForExistence(timeout: 10))
        XCTAssertEqual(point.value as? String, "Selected")
        XCTAssertEqual(app.staticTexts["review.scoreBefore"].label, score)
        XCTAssertEqual(app.textFields["review.startMs"].value as? String, "1000")
        XCTAssertEqual(app.textFields["review.endMs"].value as? String, "2000")
        assertFrame(1, in: app)
        reveal(app.buttons["replay.frame.next"], in: app); app.buttons["replay.frame.next"].tap()
        assertFrame(2, in: app)
        attachScreenshot(app, name: "replay-after-completed-export-dismissal")
    }

    @MainActor private func verifyTransport(_ app: XCUIApplication, orientation: String) throws {
        let ids = ["replay.frame.previous", "replay.play", "replay.pause", "replay.frame.next"]
        let scroll = app.scrollViews["replay.scroll"]
        for id in ids {
            let button = app.buttons[id]
            reveal(button, in: app)
            let viewport = scroll.frame.intersection(app.frame)
            XCTAssertGreaterThanOrEqual(button.frame.width, 44, id)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44, id)
            XCTAssertTrue(viewport.insetBy(dx: -1, dy: -1).contains(button.frame), "\(id): \(button.frame) inside \(viewport)")
            XCTAssertTrue(button.isHittable, id)
        }
        attachScreenshot(app, name: "replay-ax5-transport-" + orientation)
    }

    @MainActor private func openRecording(contentSize: ContentSize? = nil) throws -> XCUIApplication {
        let title = "Adaptive Replay " + UUID().uuidString.prefix(8)
        let app = XCUIApplication.launchJovra(contentSize: contentSize) { $0.demo = .off }
        let portrait = NSPredicate { _, _ in app.frame.width < app.frame.height }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: portrait, object: nil)], timeout: 10), .completed)
        app.startSinglesCapture(sessionName: title)
        XCTAssertTrue(app.buttons["capture.start"].waitForExistence(timeout: 10)); app.buttons["capture.start"].tap()
        let saved = app.staticTexts["capture.confirmedTime"]
        XCTAssertTrue(saved.waitForExistence(timeout: 15))
        let enough = NSPredicate { _, _ in (saved.label.split(separator: ":").last.flatMap { Int($0) } ?? 0) >= 4 }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: enough, object: nil)], timeout: 12), .completed)
        app.buttons["capture.stop"].tap()
        let stop = app.buttons.matching(identifier: "capture.confirmStop").firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 5)); stop.tap()
        XCTAssertTrue(app.staticTexts["capture.saved"].waitForExistence(timeout: 20)); app.buttons["capture.openLibrary"].tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.session.' AND label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10)); row.tap()
        XCTAssertTrue(app.buttons["replay.frame.next"].waitForExistence(timeout: 20))
        assertFrame(0, in: app)
        return app
    }

    @MainActor private func assertFrame(_ index: Int, in app: XCUIApplication) {
        let expected = NSPredicate { _, _ in app.staticTexts["replay.frame"].label.hasPrefix("f \(index) ·") }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: expected, object: nil)], timeout: 10), .completed)
    }
    @MainActor private func replace(_ field: XCUIElement, with text: String, in app: XCUIApplication) {
        reveal(field, in: app); field.tap()
        let count = (field.value as? String)?.count ?? 0
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: count) + text + "\n")
    }
    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        let export = app.scrollViews["export.scroll"]
        let scroll = export.exists ? export : app.scrollViews["replay.scroll"]
        func fullyVisible() -> Bool {
            element.isHittable && scroll.frame.intersection(app.frame).insetBy(dx: -1, dy: -1).contains(element.frame)
        }
        // A full swipe can skip a short control at AX5. Move toward its measured
        // center, keeping every gesture inside the foreground scroll viewport.
        for _ in 0..<24 {
            if fullyVisible() { return }
            let viewport = scroll.frame.intersection(app.frame)
            let frame = element.frame
            guard viewport.height > 44, frame.width > 0, frame.height > 0,
                  frame.width <= viewport.width + 2, frame.height <= viewport.height + 2 else {
                XCTFail("The whole control must fit its viewport: \(element.identifier) \(frame) inside \(viewport)")
                return
            }
            let offset = frame.midY - viewport.midY
            let distance = min(abs(offset) + 20, viewport.height * 0.45)
            let start = scroll.coordinate(withNormalizedOffset: .zero).withOffset(
                CGVector(dx: viewport.midX - scroll.frame.minX, dy: viewport.midY - scroll.frame.minY))
            let end = start.withOffset(CGVector(dx: 0, dy: offset >= 0 ? -distance : distance))
            XCTContext.runActivity(named: "Reveal \(element.identifier): \(frame) inside \(viewport)") { _ in
                start.press(forDuration: 0.05, thenDragTo: end,
                            withVelocity: .slow, thenHoldForDuration: 0.1)
            }
        }
        XCTAssertTrue(fullyVisible(), "The whole control must be reachable inside its scroll viewport: \(element.identifier)")
    }
}
