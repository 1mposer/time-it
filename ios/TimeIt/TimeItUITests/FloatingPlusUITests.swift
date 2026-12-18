import XCTest

/// The floating "+" button, walked on a simulator with the hermetic mock
/// backend (see `TimeItUITests` for the launch arguments).
final class FloatingPlusUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchDashboard() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE", "UITEST_LOCATION",
                               "UITEST_SKIP_OPENING", "UITEST_NOW=2026-06-19T00:30:00Z"]
        app.launch()
        return app
    }

    /// Reads the DEBUG-only probe the dashboard shows during a mock run.
    private func waitForRatingCallCount(_ expectedCount: String, in app: XCUIApplication, timeout: TimeInterval = 5) -> Bool {
        let probe = app.descendants(matching: .any)["uitest.fetchCount"]
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if probe.exists, probe.value as? String == expectedCount { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    /// Open the button, press Refresh, add an Activity from the open state,
    /// then open Settings from the bell.
    func testFloatingPlusRefreshesAddsAnActivityAndOpensSettingsFromTheBell() {
        let app = launchDashboard()
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 8))
        XCTAssertTrue(waitForRatingCallCount("1", in: app), "the launch rates once")

        // Closed: only the "+".
        let plus = app.buttons["floatingPlus"]
        XCTAssertTrue(plus.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["floatingPlus.refresh"].exists)
        XCTAssertFalse(app.buttons["floatingPlus.bell"].exists)

        // Open, notifications off: "+", bell, Refresh.
        plus.tap()
        let refresh = app.buttons["floatingPlus.refresh"]
        let bell = app.buttons["floatingPlus.bell"]
        XCTAssertTrue(refresh.waitForExistence(timeout: 3))
        XCTAssertTrue(bell.waitForExistence(timeout: 3))
        XCTAssertEqual(plus.value as? String, "Open")

        // Refresh calls the server once, and the button stays open.
        refresh.tap()
        XCTAssertTrue(waitForRatingCallCount("2", in: app), "the first press calls the server")
        XCTAssertTrue(refresh.exists, "Refresh does not close the button")
        // A second press inside 60 seconds gives a haptic and makes no call.
        refresh.tap()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(waitForRatingCallCount("2", in: app, timeout: 1), "a press inside 60 seconds makes no call")

        // "+" while open opens the Add Activity wizard and closes the button.
        plus.tap()
        let cancel = app.buttons["editor.cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), "the wizard opened from the open state")
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        XCTAssertTrue(plus.waitForExistence(timeout: 5))
        XCTAssertFalse(refresh.exists, "the button closed when the wizard opened")

        // The bell opens the Settings sheet and closes the button.
        plus.tap()
        XCTAssertTrue(bell.waitForExistence(timeout: 3))
        bell.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5), "the bell opens Settings")
        app.buttons["Done"].tap()
        XCTAssertTrue(plus.waitForExistence(timeout: 5))
        XCTAssertFalse(bell.exists, "the button closed when Settings opened")
    }
}
