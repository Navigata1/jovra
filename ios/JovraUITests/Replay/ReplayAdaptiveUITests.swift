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
        let app = try openRecording(contentSize: .accessibility5).app
        try verifyTransport(app, orientation: "portrait")
        reveal(app.buttons["transport.nextFrame"], in: app); app.buttons["transport.nextFrame"].tap()
        assertFrame(1, in: app)
        reveal(app.buttons["transport.previousFrame"], in: app); app.buttons["transport.previousFrame"].tap()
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
        let app = try openRecording().app
        reveal(app.buttons["transport.nextFrame"], in: app); app.buttons["transport.nextFrame"].tap()
        assertFrame(1, in: app)
        openPointReview(in: app)
        replace(app.textFields["review.startMs"], with: "0", in: app)
        replace(app.textFields["review.endMs"], with: "1500", in: app)
        reveal(app.buttons["review.add.A"], in: app); app.buttons["review.add.A"].tap()
        let point = app.buttons["review.point.1"]
        XCTAssertTrue(point.waitForExistence(timeout: 10)); reveal(point, in: app); point.tap()
        XCTAssertEqual(point.value as? String, "Selected")
        assertFrame(0, in: app) // Selecting a point now seeks to its start on the session clock.
        let score = app.staticTexts["review.scoreBefore"].label
        replace(app.textFields["review.startMs"], with: "1000", in: app)
        replace(app.textFields["review.endMs"], with: "2000", in: app)
        reveal(app.buttons["transport.nextFrame"], in: app); app.buttons["transport.nextFrame"].tap()
        assertFrame(1, in: app)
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
        reveal(app.buttons["transport.nextFrame"], in: app); app.buttons["transport.nextFrame"].tap()
        assertFrame(2, in: app)
        attachScreenshot(app, name: "replay-after-completed-export-dismissal")
    }

    @MainActor
    func testPausedRecordingKeepsTheWholeTimelineAndSelectsALaterPointAcrossTheGap() throws {
        let journey = try openRecording(paused: true)
        let app = journey.app
        let gap = try XCTUnwrap(journey.gap)
        let time = app.staticTexts["replay.time"]
        XCTAssertTrue(time.waitForExistence(timeout: 10))
        let duration = try clockSeconds(String(try XCTUnwrap(time.label.split(separator: "/").last)))
        XCTAssertGreaterThanOrEqual(duration, journey.confirmed, "The first selected file must not truncate the session clock")
        XCTAssertGreaterThan(duration, gap.end + 2)
        XCTAssertTrue(app.descendants(matching: .any)["replay.sample"].firstMatch.exists)

        openPointReview(in: app)
        let start = gap.end + 1
        replace(app.textFields["review.startMs"], with: String(start * 1_000), in: app)
        replace(app.textFields["review.endMs"], with: String((start + 1) * 1_000), in: app)
        reveal(app.buttons["review.add.A"], in: app); app.buttons["review.add.A"].tap()
        let point = app.buttons["review.point.1"]
        XCTAssertTrue(point.waitForExistence(timeout: 10)); reveal(point, in: app); point.tap()
        XCTAssertEqual(point.value as? String, "Selected")
        let picker = app.buttons["replay.segmentPicker"]
        let second = NSPredicate { _, _ in picker.label.contains("Segment 2") }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: second, object: nil)], timeout: 15), .completed)
        let frame = try XCTUnwrap((app.buttons["playback.readout"].value as? String)?.split(separator: "·").first)
        XCTAssertGreaterThan(try XCTUnwrap(Int(frame.dropFirst(2).trimmingCharacters(in: .whitespaces))), 0)
        let position = try clockSeconds(String(try XCTUnwrap(time.label.split(separator: "/").first)))
        XCTAssertTrue((start - 1...start).contains(position), "The displayed frame is within one frame's truncated second of the point start")

        let timeline = app.descendants(matching: .any)["replay.timeline"].firstMatch
        reveal(timeline, in: app)
        let middle = Double(gap.start + gap.end) / 2
        let x = 10 + (timeline.frame.width - 20) * middle / Double(duration)
        timeline.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: timeline.frame.height / 2)).tap()
        XCTAssertTrue(app.otherElements["replay.recordingGap"].waitForExistence(timeout: 10))
        XCTAssertTrue(picker.label.contains("No segment selected"), "A gap cannot label an unrelated file as selected")
        XCTAssertTrue(app.buttons["playback.readout"].waitForNonExistence(timeout: 5))
        for name in ["Segment 2", "Segment 1"] {
            reveal(picker, in: app); picker.tap()
            let option = app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 5)); option.tap()
            let selected = NSPredicate { _, _ in picker.label.contains(name) }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: selected, object: nil)], timeout: 15), .completed)
            assertFrame(0, in: app)
        }
        XCTAssertEqual(point.value as? String, "Selected", "Segment navigation preserves the saved point selection")
        attachScreenshot(app, name: "replay-paused-recording-whole-timeline")
    }

    @MainActor private func verifyTransport(_ app: XCUIApplication, orientation: String) throws {
        let ids = ["transport.previousFrame", "transport.playPause", "transport.nextFrame"]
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
        // T28 uses one toggle for the same Play and Pause actions. Check the active Pause
        // state's whole hit target too, then return to the literal first frame for stepping.
        let toggle = app.buttons["transport.playPause"]
        reveal(toggle, in: app)
        XCTAssertEqual(toggle.label, "Play")
        toggle.tap()
        let playing = NSPredicate { _, _ in toggle.label == "Pause" }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: playing, object: nil)], timeout: 5), .completed)
        let pauseFrame = toggle.frame
        XCTAssertGreaterThanOrEqual(pauseFrame.width, 44)
        XCTAssertGreaterThanOrEqual(pauseFrame.height, 44)
        XCTAssertTrue(scroll.frame.intersection(app.frame).insetBy(dx: -1, dy: -1).contains(pauseFrame))
        XCTAssertTrue(toggle.isHittable)
        XCTAssertEqual(toggle.label, "Pause", "Playback must still be active when the Pause action is exercised")
        toggle.tap()
        let paused = NSPredicate { _, _ in toggle.label == "Play" }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: paused, object: nil)], timeout: 5), .completed)
        let timeline = app.descendants(matching: .any)["replay.timeline"].firstMatch
        reveal(timeline, in: app)
        timeline.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 1, dy: 0)).tap()
        assertFrame(0, in: app)
        attachScreenshot(app, name: "replay-ax5-transport-" + orientation)
    }

    @MainActor private func openRecording(contentSize: ContentSize? = nil, paused: Bool = false) throws
        -> (app: XCUIApplication, gap: (start: Int, end: Int)?, confirmed: Int) {
        let title = "Adaptive Replay " + UUID().uuidString.prefix(8)
        let app = XCUIApplication.launchJovra(contentSize: contentSize) { $0.demo = .off; $0.library = .fresh }
        let portrait = NSPredicate { _, _ in app.frame.width < app.frame.height }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: portrait, object: nil)], timeout: 10), .completed)
        app.startSinglesCapture(sessionName: title)
        XCTAssertTrue(app.buttons["capture.start"].waitForExistence(timeout: 10)); app.buttons["capture.start"].tap()
        let saved = app.staticTexts["capture.confirmedTime"]
        XCTAssertTrue(saved.waitForExistence(timeout: 15))
        let enough = NSPredicate { _, _ in (saved.label.split(separator: ":").last.flatMap { Int($0) } ?? 0) >= 4 }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: enough, object: nil)], timeout: 12), .completed)
        var gap: (start: Int, end: Int)?
        if paused {
            app.buttons["capture.pause"].tap()
            XCTAssertTrue(app.buttons["capture.resume"].waitForExistence(timeout: 15))
            // Deliberately record an absence, not a stabilization retry: the session clock must keep it.
            let pauseStart = Date()
            let threeSecondGap = NSPredicate { _, _ in Date().timeIntervalSince(pauseStart) >= 3 }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: threeSecondGap, object: nil)], timeout: 5), .completed)
            app.buttons["capture.resume"].tap()
            let entry = app.descendants(matching: .any)["capture.gap.0"].firstMatch
            XCTAssertTrue(entry.waitForExistence(timeout: 10))
            let range = try XCTUnwrap(entry.label.range(of: "[0-9]+:[0-9]{2}–[0-9]+:[0-9]{2}", options: .regularExpression))
            let clocks = entry.label[range].split(separator: "–")
            gap = (try clockSeconds(String(clocks[0])), try clockSeconds(String(clocks[1])))
            let end = try XCTUnwrap(gap?.end)
            XCTAssertGreaterThanOrEqual(end - (gap?.start ?? end), 3, "The stored clock must retain the deliberate pause")
            let secondFileSaved = NSPredicate { _, _ in (saved.label.split(separator: ":").last.flatMap { Int($0) } ?? 0) >= end + 4 }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: secondFileSaved, object: nil)], timeout: 15), .completed)
        }
        let confirmed = confirmedSeconds(saved)
        app.buttons["capture.stop"].tap()
        let stop = app.buttons.matching(identifier: "capture.confirmStop").firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 5)); stop.tap()
        XCTAssertTrue(app.staticTexts["capture.saved"].waitForExistence(timeout: 20)); app.buttons["capture.openLibrary"].tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.session.' AND label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10)); openSavedSession(named: title, in: app)
        XCTAssertTrue(app.buttons["transport.nextFrame"].waitForExistence(timeout: 20))
        assertFrame(0, in: app)
        return (app, gap, confirmed)
    }

    @MainActor private func confirmedSeconds(_ element: XCUIElement) -> Int {
        element.label.split(separator: ":").last.flatMap { Int($0) } ?? 0
    }

    private func clockSeconds(_ text: String) throws -> Int {
        let digits = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":")
        let values = try digits.map { try XCTUnwrap(Int($0)) }
        return values.reduce(0) { $0 * 60 + $1 }
    }

    @MainActor private func assertFrame(_ index: Int, in app: XCUIApplication) {
        let expected = NSPredicate { _, _ in (app.buttons["playback.readout"].value as? String)?.hasPrefix("f \(index) ·") == true }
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
            // The T28 center contains the interactive jog/readout. Pan the same padded
            // gutter as ReplayJourneyControls, rather than asking a video control to scroll.
            let x = app.frame.width > app.frame.height ? viewport.maxX - 8 : viewport.minX + 8
            let start = scroll.coordinate(withNormalizedOffset: .zero).withOffset(
                CGVector(dx: x - scroll.frame.minX, dy: viewport.midY - scroll.frame.minY))
            let end = start.withOffset(CGVector(dx: 0, dy: offset >= 0 ? -distance : distance))
            XCTContext.runActivity(named: "Reveal \(element.identifier): \(frame) inside \(viewport)") { _ in
                start.press(forDuration: 0.05, thenDragTo: end,
                            withVelocity: .slow, thenHoldForDuration: 0.1)
            }
        }
        XCTAssertTrue(fullyVisible(), "The whole control must be reachable inside its scroll viewport: \(element.identifier)")
    }
}
