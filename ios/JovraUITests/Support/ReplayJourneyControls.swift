import XCTest

@MainActor func openPointReview(in app: XCUIApplication) {
    let button = app.buttons["review.details"]
    XCTAssertTrue(button.waitForExistence(timeout: 10))
    revealReplayControl(button, in: app)
    button.tap()
    XCTAssertTrue(app.textFields["review.startMs"].waitForExistence(timeout: 5))
}

/// Point fields can be far below the interactive video, timeline and jog strip.
@MainActor func revealReplayControl(_ element: XCUIElement, in app: XCUIApplication) {
    let export = app.scrollViews["export.scroll"]
    let scroll = export.exists ? export : app.scrollViews["replay.scroll"]
    for _ in 0..<16 {
        let viewport = scroll.frame.intersection(app.windows.firstMatch.frame)
        let target = element.frame
        guard !viewport.isEmpty, !target.isEmpty else { break }
        if viewport.insetBy(dx: 0, dy: 4).contains(CGPoint(x: target.midX, y: target.midY)), element.isHittable { return }
        let offset = target.midY - viewport.midY
        // Pan the padded edge instead of the jog strip, timeline or filter controls.
        let x = app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height ? viewport.maxX - 8 : viewport.minX + 8
        let y = viewport.minY + viewport.height * (offset > 0 ? 0.82 : 0.18)
        let start = scroll.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: x - scroll.frame.minX, dy: y - scroll.frame.minY))
        let distance = min(abs(offset) + 20, viewport.height * 0.5)
        let end = start.withOffset(CGVector(dx: 0, dy: offset > 0 ? -distance : distance))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
    }
    XCTAssertTrue(element.isHittable, "Cannot reach \(element.identifier) at \(element.frame) inside \(scroll.frame)")
}

/// The actual frame readout is a button whose spoken value names the current frame.
@MainActor func assertReplayFrame(_ index: Int, in app: XCUIApplication, timeout: TimeInterval = 10,
                                  file: StaticString = #filePath, line: UInt = #line) {
    let readout = app.buttons["playback.readout"]
    let expected = NSPredicate { _, _ in
        readout.exists && (readout.value as? String)?.hasPrefix("f \(index) ·") == true
    }
    XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: expected, object: nil)], timeout: timeout),
                   .completed, "Expected frame \(index), actual value: \(readout.exists ? String(describing: readout.value) : "<missing>")", file: file, line: line)
}
