import XCTest

final class NativeExportUITests: XCTestCase {
    @MainActor
    func testExistingExportRouteRefusesMissingSessionWithoutRangeControls() throws {
        continueAfterFailure = false
        let app = XCUIApplication.launchJovra { $0.startRoute = "sheet.clipExport" }
        let error = app.descendants(matching: .any).matching(identifier: "export.error").firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 5), "a missing session is an error, not an empty range")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "export.from").firstMatch.exists)
        XCTAssertFalse(app.textFields["export.from"].exists, "no millisecond text fields")
        XCTAssertFalse(app.buttons["export.create"].exists)
        XCTAssertFalse(app.buttons["export.share"].exists)
        XCTAssertFalse(app.staticTexts["export.done"].exists)
        attachScreenshot(app, name: "export-missing-session")
        assertHitTargets(in: app)
        try auditScreen(app)
    }
}
