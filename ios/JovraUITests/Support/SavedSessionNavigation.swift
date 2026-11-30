import XCTest

/// Opens a saved session through the visible part of its card. In landscape the tab bar can
/// cover the element's default tap point even though the row already exists in the AX tree.
@MainActor func openSavedSession(named title: String, in app: XCUIApplication,
                                 file: StaticString = #filePath, line: UInt = #line) {
    let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'library.session.' AND label CONTAINS %@", title)).firstMatch
    let scroll = app.scrollViews.firstMatch
    let tabBar = app.descendants(matching: .any).matching(identifier: "tabBar").firstMatch
    guard scroll.waitForExistence(timeout: 10), tabBar.exists else {
        XCTFail("Expected the Sessions list and tab bar", file: file, line: line)
        return
    }
    for _ in 0..<12 {
        let bounds = scroll.frame.intersection(app.windows.firstMatch.frame)
        let top = max(bounds.minY, app.statusBars.firstMatch.exists ? app.statusBars.firstMatch.frame.maxY : bounds.minY)
        let bottom = min(bounds.maxY, tabBar.frame.minY)
        let viewport = CGRect(x: bounds.minX, y: top, width: bounds.width, height: max(0, bottom - top))
        guard viewport.height >= 44 else {
            XCTFail("The session list has no visible tap area (\(viewport))", file: file, line: line)
            return
        }
        if row.exists {
            let visible = row.frame.intersection(viewport.insetBy(dx: 4, dy: 4))
            if visible.width >= 44, visible.height >= 44 {
                // Use the leading half. The trailing corner has its own delete control.
                let middle = CGPoint(x: row.frame.midX, y: row.frame.midY)
                if visible.contains(middle), row.isHittable {
                    row.tap()
                } else {
                    row.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
                        dx: visible.minX + visible.width * 0.3 - row.frame.minX,
                        dy: visible.midY - row.frame.minY)).tap()
                }
                XCTAssertTrue(app.buttons["replay.close"].waitForExistence(timeout: 10),
                              "Tapping the visible session card must open Replay", file: file, line: line)
                return
            }
        }
        let start = scroll.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
            dx: viewport.midX - scroll.frame.minX, dy: viewport.minY + viewport.height * 0.83 - scroll.frame.minY))
        let end = start.withOffset(CGVector(dx: 0, dy: -viewport.height * 0.55))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
    }
    XCTFail("Could not reach session \(row.frame) in list \(scroll.frame), window \(app.windows.firstMatch.frame), above tabs \(tabBar.frame)", file: file, line: line)
}
