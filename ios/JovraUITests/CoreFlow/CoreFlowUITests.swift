import XCTest

/// Public recording, saved library, decoded replay and durable score-correction seam.
final class CoreFlowUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    func testActualRecordingReviewedCorrectionExportAndReopen() throws {
        let title = "CoreFlow " + UUID().uuidString.prefix(8)
        let app = XCUIApplication.launchJovra { $0.demo = .off }
        app.startSinglesCapture(sessionName: title)
        XCTAssertTrue(app.buttons["capture.start"].waitForExistence(timeout: 10))
        app.buttons["capture.start"].tap()
        let saved = app.staticTexts["capture.confirmedTime"]
        XCTAssertTrue(saved.waitForExistence(timeout: 15))
        let enough = NSPredicate { _, _ in
            let seconds = saved.label.split(separator: ":").last.flatMap { Int($0) } ?? 0
            return seconds >= 4
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: enough, object: nil)], timeout: 12), .completed)
        app.buttons["capture.stop"].tap()
        let stop = app.buttons.matching(identifier: "capture.confirmStop").firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 5)); stop.tap()
        XCTAssertTrue(app.staticTexts["capture.saved"].waitForExistence(timeout: 20))
        app.buttons["capture.openLibrary"].tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.session.' AND label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10)); row.tap()
        XCTAssertTrue(app.buttons["transport.playPause"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.descendants(matching: .any)["replay.sample"].firstMatch.exists)
        let readout = app.buttons["playback.readout"]
        XCTAssertTrue(readout.waitForExistence(timeout: 20))
        app.buttons["transport.nextFrame"].tap()
        let nextFrame = NSPredicate { _, _ in (readout.value as? String)?.hasPrefix("f 1 ·") == true }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: nextFrame, object: nil)], timeout: 10), .completed)
        openPointReview(in: app)
        for (index, winner) in ["A", "A", "A", "B"].enumerated() {
            replace(app.textFields["review.startMs"], with: String(index * 500))
            replace(app.textFields["review.endMs"], with: String((index + 1) * 500))
            reveal(app.buttons["review.add." + winner], in: app)
            app.buttons["review.add." + winner].tap()
            XCTAssertTrue(app.buttons["review.point.\(index + 1)"].waitForExistence(timeout: 10))
        }
        reveal(app.buttons["review.point.1"], in: app); app.buttons["review.point.1"].tap()
        reveal(app.buttons["review.correct.B"], in: app); app.buttons["review.correct.B"].tap()
        reveal(app.buttons["review.point.2"], in: app); app.buttons["review.point.2"].tap()
        XCTAssertTrue(app.staticTexts["review.scoreBefore"].label.contains("0–15"))
        XCTAssertTrue(app.staticTexts["review.pointsWon.A"].label.contains("2/4"))
        XCTAssertTrue(app.staticTexts["review.score.sample"].waitForExistence(timeout: 5), "Synthetic selected score stays labelled beside its value")
        XCTAssertTrue(app.staticTexts["review.pointsWon.sample"].exists, "Synthetic stat stays labelled after the header scrolls away")
        XCTAssertTrue(app.staticTexts["review.firstServes.A"].label.hasSuffix("—"))
        XCTAssertTrue(app.staticTexts["review.shots"].label.hasSuffix("—"))
        attachScreenshot(app, name: "replay-reviewed-correction")
        try auditScreen(app, scrollIdentifier: "replay.scroll")
        reveal(app.buttons["replay.export"], in: app); app.buttons["replay.export"].tap()
        XCTAssertTrue(app.textFields["export.from"].waitForExistence(timeout: 15))
        replace(app.textFields["export.from"], with: "0")
        replace(app.textFields["export.to"], with: "1000")
        XCTAssertTrue(app.buttons["export.create"].isEnabled)
        app.buttons["export.create"].tap()
        XCTAssertTrue(app.staticTexts["export.done"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["export.share"].isEnabled)
        attachScreenshot(app, name: "core-flow-export-finished")
        try auditScreen(app, scrollIdentifier: "export.scroll")
        app.buttons["sheet.close"].tap()
        app.buttons["replay.close"].tap(); app.terminate(); app.launch()
        app.buttons["tab.sessions"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10)); row.tap()
        openPointReview(in: app)
        reveal(app.buttons["review.point.2"], in: app); app.buttons["review.point.2"].tap()
        XCTAssertTrue(app.staticTexts["review.scoreBefore"].label.contains("0–15"))
    }

    @MainActor private func openPointReview(in app: XCUIApplication) {
        let button = app.buttons["review.details"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        reveal(button, in: app)
        button.tap()
        XCTAssertTrue(app.textFields["review.startMs"].waitForExistence(timeout: 5))
    }

    @MainActor private func replace(_ field: XCUIElement, with text: String) {
        reveal(field, in: XCUIApplication()); field.tap()
        let count = (field.value as? String)?.count ?? 0
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: count) + text + "\n")
    }
    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<6 { if element.isHittable { return }; app.swipeUp() }
        for _ in 0..<6 { if element.isHittable { return }; app.swipeDown() }
        XCTAssertTrue(element.isHittable)
    }
}
