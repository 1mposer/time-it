import XCTest

/// Settings is one root page with sub-pages (PR-076). This file opens each
/// sub-page from the root and returns. It also holds the small helpers the
/// other Settings UI tests use to reach a row that now sits on a sub-page.
final class SettingsPagesUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchAndOpenSettings() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE", "UITEST_LOCATION",
                               "UITEST_NOW=2026-06-19T00:30:00Z", "UITEST_SKIP_OPENING"]
        app.launch()
        let gear = app.buttons["settingsGear"]
        XCTAssertTrue(gear.waitForExistence(timeout: 5))
        gear.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        return app
    }

    /// The root carries no "About" heading and no grey paragraph; every
    /// sub-page opens from its row and the back button returns to the root.
    func testEachSettingsSubPageOpensAndReturns() {
        let app = launchAndOpenSettings()

        XCTAssertFalse(app.staticTexts["About"].exists, "no About heading on the root")
        XCTAssertFalse(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'Time it uses your home location'")).firstMatch.exists,
                       "the location paragraph is not on the root")
        XCTAssertFalse(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'A morning summary'")).firstMatch.exists,
                       "the notifications sentence is not on the root")

        let subPages: [(row: String, title: String, content: String)] = [
            ("settings.row.home", "Location", "location.status"),
            ("settings.row.notifications", "Notifications", "settings.notifications"),
            ("settings.row.windSpeed", "Wind speed", "settings.windSpeedUnit.kmh"),
            ("settings.row.feedback", "Feedback", "settings.feedback.suggestion"),
            ("settings.row.locationPolicy", "Location Policy", "settings.locationPolicy"),
            ("settings.row.credits", "Credits", "settings.weatherCredit"),
        ]
        for subPage in subPages {
            app.openSettingsRow(subPage.row)
            XCTAssertTrue(app.navigationBars[subPage.title].waitForExistence(timeout: 5),
                          "\(subPage.row) opens a page titled \(subPage.title)")
            XCTAssertTrue(app.descendants(matching: .any)[subPage.content].waitForExistence(timeout: 5),
                          "\(subPage.title) shows \(subPage.content)")
            app.leaveSettingsPage()
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5),
                          "back from \(subPage.title) lands on the root")
        }
    }
}

extension XCUIApplication {
    /// Scrolls the open Settings list until the row `identifier` can be
    /// tapped, then taps it.
    func openSettingsRow(_ identifier: String) {
        let row = descendants(matching: .any)[identifier]
        for _ in 0..<6 where !(row.exists && row.isHittable) {
            swipeUp()
        }
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Settings offers \(identifier)")
        row.tap()
    }

    /// The back button of a pushed Settings page.
    func leaveSettingsPage() {
        let back = navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 5), "a pushed Settings page has a back button")
        back.tap()
    }
}
