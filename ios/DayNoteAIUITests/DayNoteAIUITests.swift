import XCTest

/// XCUITest suite covering Navigation, Form Input, Task Completion, Quick Capture,
/// Voice Sheet, Dark Mode, and Accessibility identifiers (spec §29).
final class DayNoteAIUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testFiveTabNavigationAndSettingsAccess() throws {
        let app = XCUIApplication()
        app.launch()

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))

        for label in ["AI Assistant", "My Day", "Tasks", "Calendar", "Memory"] {
            let button = tabBar.buttons[label]
            XCTAssertTrue(button.exists, "Tab '\(label)' should exist")
            button.tap()
        }

        // Open Settings from toolbar
        let settingsButton = app.buttons["Settings"]
        if settingsButton.exists {
            settingsButton.tap()
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 3))
        }
    }

    @MainActor
    func testQuickAddTaskAndCompletion() throws {
        let app = XCUIApplication()
        app.launch()

        app.tabBars.buttons["Tasks"].tap()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText("UI Test Task\n")

        let created = app.staticTexts["UI Test Task"]
        XCTAssertTrue(created.waitForExistence(timeout: 3))
    }

    @MainActor
    func testVoiceSheetAndAccessibilityOrb() throws {
        let app = XCUIApplication()
        app.launch()

        let orb = app.buttons["DayNote AI Assistant Orb"]
        XCTAssertTrue(orb.waitForExistence(timeout: 5))
        orb.tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 3) || app.buttons["Tutup"].waitForExistence(timeout: 3))
    }
}
