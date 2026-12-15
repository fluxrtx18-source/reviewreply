import XCTest

final class SmokeTests: XCTestCase {
    /// Onboarding -> compose -> generate -> responses -> history, with canned replies and an in-memory store.
    @MainActor
    func testOnboardingToHistory() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-aiState", "available", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        let next = app.buttons["Next"]
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        next.tap()
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        next.tap()
        let start = app.buttons["Start Free — 1 Reply/Day"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()

        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        editor.typeText("The staff were rude and the food arrived cold. Very disappointing visit.")
        let write = app.buttons["Write replies"]
        XCTAssertTrue(write.isEnabled)
        write.tap()

        XCTAssertTrue(app.navigationBars["Replies"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Copy"].firstMatch.exists)

        app.tabBars.buttons["History"].tap()
        XCTAssertTrue(app.staticTexts["The staff were rude and the food arrived cold. Very disappointing visit."].waitForExistence(timeout: 5))
    }
}
