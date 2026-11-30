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
        let viewport = scroll.frame.intersection(app.frame)
        let target = element.frame
        guard !viewport.isEmpty, !target.isEmpty else { break }
        if viewport.insetBy(dx: 0, dy: 4).contains(CGPoint(x: target.midX, y: target.midY)), element.isHittable { return }
        let offset = target.midY - viewport.midY
        // Pan the padded edge instead of the jog strip, timeline or filter controls.
        let x = app.frame.width > app.frame.height ? viewport.maxX - 8 : viewport.minX + 8
        let y = viewport.minY + viewport.height * (offset > 0 ? 0.82 : 0.18)
        let start = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: x - app.frame.minX, dy: y - app.frame.minY))
        let distance = min(abs(offset) + 20, viewport.height * 0.5)
        let end = start.withOffset(CGVector(dx: 0, dy: offset > 0 ? -distance : distance))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
    }
    XCTAssertTrue(element.isHittable, "Cannot reach \(element.identifier) at \(element.frame) inside \(scroll.frame)")
}
