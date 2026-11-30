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
        if element.isHittable { return }
        let viewport = scroll.frame.intersection(app.frame)
        let target = element.frame
        guard !viewport.isEmpty, !target.isEmpty else { break }
        let offset = target.midY - viewport.midY
        let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: offset > 0 ? 0.85 : 0.15))
        let distance = min(abs(offset) + 20, viewport.height * 0.5)
        let end = start.withOffset(CGVector(dx: 0, dy: offset > 0 ? -distance : distance))
        start.press(forDuration: 0.05, thenDragTo: end)
    }
    XCTAssertTrue(element.isHittable, "Cannot reach \(element.identifier) at \(element.frame) inside \(scroll.frame)")
}
