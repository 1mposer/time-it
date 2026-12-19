import XCTest

/// The floating "+" button, walked on a simulator with the hermetic mock
/// backend (see `TimeItUITests` for the launch arguments).
final class FloatingPlusUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchDashboard(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE", "UITEST_LOCATION",
                               "UITEST_SKIP_OPENING", "UITEST_NOW=2026-06-19T00:30:00Z"] + extraArguments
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

    /// Owner ruling 9: a user who chose "Don't show again" in an earlier
    /// version sees the bell again. `UITEST_OLD_DONT_SHOW_AGAIN` stores that
    /// old choice before the app reads its preferences.
    func testTheBellShowsForAUserWhoChoseDontShowAgainInTheOldVersion() {
        let app = launchDashboard(extraArguments: ["UITEST_OLD_DONT_SHOW_AGAIN"])
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 8))
        app.buttons["floatingPlus"].tap()
        XCTAssertTrue(app.buttons["floatingPlus.bell"].waitForExistence(timeout: 3),
                      "the stored old choice must not hide the bell")
    }

    /// Owner ruling 18 December: with the button open, one swipe on the list
    /// closes the button AND scrolls the list in the same move.
    func testOneSwipeOnTheListClosesTheOpenButtonAndScrollsTheList() {
        let app = launchDashboard(extraArguments: ["UITEST_SEED_AT_CAP"])
        let card = app.buttons["card.cycling"]
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        let topBeforeTheSwipe = card.frame.minY

        app.buttons["floatingPlus"].tap()
        XCTAssertTrue(app.buttons["floatingPlus.refresh"].waitForExistence(timeout: 3))
        app.swipeUp()

        XCTAssertTrue(app.buttons["floatingPlus.refresh"].waitForNonExistence(timeout: 3),
                      "the swipe closed the small buttons")
        XCTAssertLessThan(card.frame.minY, topBeforeTheSwipe - 20,
                          "the same swipe also moved the list")
    }

    /// Owner ruling 18 December: with the button open, a pull on the list
    /// closes the button and refreshes. No call was made in the last 60
    /// seconds (the launch fetch does not go through the refresh limit), so
    /// the pull calls the server.
    func testAPullWhileOpenClosesTheButtonAndRefreshes() {
        let app = launchDashboard()
        let card = app.buttons["card.cycling"]
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForRatingCallCount("1", in: app), "the launch rates once")

        app.buttons["floatingPlus"].tap()
        XCTAssertTrue(app.buttons["floatingPlus.refresh"].waitForExistence(timeout: 3))

        let start = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 320)))

        XCTAssertTrue(app.buttons["floatingPlus.refresh"].waitForNonExistence(timeout: 3),
                      "the pull closed the button")
        XCTAssertTrue(waitForRatingCallCount("2", in: app), "the same pull refreshed")
    }

    /// A tap outside the three buttons closes the button and reaches nothing
    /// else: a tap on a card does not open its detail.
    func testATapOnACardWhileOpenOnlyClosesTheButton() {
        let app = launchDashboard()
        let card = app.buttons["card.cycling"]
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        app.buttons["floatingPlus"].tap()
        XCTAssertTrue(app.buttons["floatingPlus.refresh"].waitForExistence(timeout: 3))

        card.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.25)).tap()

        XCTAssertTrue(app.buttons["floatingPlus.refresh"].waitForNonExistence(timeout: 3), "the tap closed it")
        XCTAssertFalse(app.navigationBars["Cycling"].waitForExistence(timeout: 1.5),
                       "and did not open the card's detail")
    }

    /// The same for the header: a tap on the appearance toggle only closes.
    func testATapOnTheHeaderWhileOpenOnlyClosesTheButton() {
        let app = launchDashboard()
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 8))
        let toggle = app.buttons["appearanceToggle"]
        let labelBefore = toggle.label
        app.buttons["floatingPlus"].tap()
        XCTAssertTrue(app.buttons["floatingPlus.refresh"].waitForExistence(timeout: 3))

        toggle.tap()

        XCTAssertTrue(app.buttons["floatingPlus.refresh"].waitForNonExistence(timeout: 3))
        XCTAssertEqual(toggle.label, labelBefore, "the tap did not switch the appearance")
    }

    /// The drawn discs are pictures only. Closed, the button offers the "+"
    /// alone; open, the "+", the bell and Refresh, and no loose pictures of
    /// a bell or an arrow (an SF Symbol reads "Notifications" or "Refresh").
    func testTheButtonOffersOnlyItsButtonsToAccessibility() {
        let app = launchDashboard()
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 8))
        let plus = app.buttons["floatingPlus"]
        XCTAssertTrue(plus.waitForExistence(timeout: 5))
        attachAccessibilityTree(of: app, named: "floating-plus-tree-closed")
        XCTAssertFalse(app.images["Notifications"].exists, "closed: no picture of the bell")
        XCTAssertFalse(app.images["Refresh"].exists, "closed: no picture of the Refresh arrow")

        plus.tap()
        XCTAssertTrue(app.buttons["floatingPlus.refresh"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["floatingPlus.bell"].exists)
        attachAccessibilityTree(of: app, named: "floating-plus-tree-open")
        XCTAssertFalse(app.images["Notifications"].exists, "open: the bell is a button, not a picture")
        XCTAssertFalse(app.images["Refresh"].exists, "open: Refresh is a button, not a picture")
    }

    /// Keeps the whole element tree with the result, so any other loose
    /// element can be traced to its parent.
    private func attachAccessibilityTree(of app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(string: app.debugDescription)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
