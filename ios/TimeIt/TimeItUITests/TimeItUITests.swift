import UIKit
import XCTest

/// Acceptance tests for the dashboard and the authoring layer. The app is
/// launched with a hermetic mock backend (launch arguments below), so the
/// suite is deterministic — no Node server or Meteosource key needed.
/// - `UITEST_MOCK_SUCCESS`: canned ForecastResponse (first activity windowed
///   today, second windowed tomorrow, the rest null).
/// - `UITEST_MOCK_FAILURE`: the API throws providerUnavailable (server down / 502).
/// - `UITEST_RESET`: wipes persisted activities + preferences (incl. the
///   last-resolved cache and the dismissals keys) so each test starts
///   from first-launch state (omit to test persistence).
/// - `UITEST_SEED_LIVE`: pre-persists the two fixture activities as LIVE
///   (ranges confirmed) — the real first launch is an empty store (no
///   request, no cards), so card/flow tests scaffold on this instead.
/// - `UITEST_SEED_AT_CAP` (instead of `UITEST_SEED_LIVE`): pre-persists a
///   full list — the two fixture activities plus live copies up to the soft
///   cap of 10 — so the Activity-limit test starts at the cap.
/// - `UITEST_LOCATION`: mock location provider returns a fixed fix — without
///   it the provider never resolves and the app shows the no-location empty
///   state (the Dubai fallback is deleted).
/// - `UITEST_LOCATION_DENIED`: no fix and a `.denied` status — the "fresh
///   install, location denied" path.
/// - `UITEST_PUSH_DENY`: the mock notification authorizer denies instead of
///   granting — the push opt-in toggle must revert.
/// - `UITEST_FEEDBACK_FAIL`: the mock feedback route throws a 500 — the
///   non-204 path must keep the typed text and offer retry.
/// - `UITEST_ERASE_FAIL`: the mock erase route answers a 500 — "Delete my
///   data" must delete nothing and say nothing was deleted.
/// - `UITEST_ERASE_TIMEOUT`: the mock erase route times out — "Delete my
///   data" must delete nothing and say it couldn't confirm the deletion.
/// - `UITEST_ERASE_HANG`: the mock erase call stays in flight for 30 s
///   (then times out) — the window to check the sheet is locked mid-call.
/// - `UITEST_LOCATION_LATE` (with `UITEST_LOCATION`): access is granted
///   but the fix lands a second after launch, then a refined fix ~30 m
///   away — the way the real provider delivers it.
/// - Probes (hidden 1pt elements on the dashboard, read with it on screen):
///   `uitest.fetchCount` (rating calls), `uitest.lastCoordinates` (the last
///   rating call's lat,lon at 2 dp), `uitest.eraseCalls`,
///   `uitest.lastFeedback` ("<kind>: <message>"), `uitest.pushPrompts`.
/// - `UITEST_NOW=<ISO8601>`: pins the passed-hour clock. `launchApp` adds
///   `UITEST_NOW=2026-06-19T00:30:00Z` (4:30am Dubai, before every seeded
///   Range) unless the caller passes its own, so the pills and strips show
///   their live colours on the simulator instead of passed-grey.
/// - `UITEST_APPEARANCE=dark|light`: pins the colour scheme; absent = the
///   simulator's system appearance (the app no longer pins Light).
/// - `contentSize:` (launch helper) passes the system launch argument
///   `-UIPreferredContentSizeCategoryName <category>` — the app's text size
///   for that run, with no app code (the Dynamic Type pass, build 8).
final class TimeItUITests: XCTestCase {

    // MARK: - Launch helpers

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// 4:30am Dubai on the fixture's day 0 — before every seeded Range, so
    /// every run (whatever its other arguments) shows the live look.
    private static let pinnedNow = "UITEST_NOW=2026-06-19T00:30:00Z"

    private func launchApp(arguments: [String] = ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE", "UITEST_LOCATION"],
                           contentSize: UIContentSizeCategory? = nil,
                           skipOpening: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        // The clock pin rides along unless the caller pins its own instant.
        let pinsOwnClock = arguments.contains { $0.hasPrefix("UITEST_NOW=") }
        app.launchArguments = pinsOwnClock ? arguments : arguments + [Self.pinnedNow]
        // The opening sequence is skipped except where a test watches it.
        if skipOpening { app.launchArguments.append("UITEST_SKIP_OPENING") }
        if let contentSize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", contentSize.rawValue]
        }
        app.launch()
        return app
    }

    /// The only edit door (owner ruling 2026-10-06 #2 — the card gear is
    /// gone): tap the card, then the detail's Edit metrics circle. Edit mode
    /// unlocks every wizard tab, so callers tab on from there.
    private func openEditorFromDetail(_ activityId: String, in app: XCUIApplication) {
        let card = app.buttons["card.\(activityId)"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        tapCardBody(card)
        let editMetrics = app.buttons["detail.editMetrics"]
        XCTAssertTrue(editMetrics.waitForExistence(timeout: 5), "the detail's edit circles")
        editMetrics.tap()
        XCTAssertTrue(app.buttons["editor.cancel"].waitForExistence(timeout: 5), "the editor sheet is up")
    }

    /// Opens the detail through the card body (the ring's corner) — the
    /// card's week dots are their own day-jump buttons (note 16), so a
    /// centre tap can land on one and open a later day.
    private func tapCardBody(_ card: XCUIElement) {
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.25)).tap()
    }

    /// Next until Review (edit mode passes every gate; an unconfirmed Range
    /// takes its second press).
    private func advanceToReview(in app: XCUIApplication) {
        let save = app.buttons["editor.save"]
        var presses = 0
        while !save.exists, presses < 8 {
            app.buttons["editor.nextStep"].tap()
            presses += 1
        }
        XCTAssertTrue(save.waitForExistence(timeout: 5), "on the Review step")
    }

    /// Back until the Name step.
    private func goBackToName(in app: XCUIApplication) {
        let name = app.textFields["editor.name"]
        var presses = 0
        while !name.exists, presses < 6 {
            app.buttons["editor.back"].tap()
            presses += 1
        }
        XCTAssertTrue(name.waitForExistence(timeout: 5), "on the Name step")
    }

    private func cardCount(in app: XCUIApplication) -> Int {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'card.'")).count
    }

    /// SwiftUI Form rows are lazy — an offscreen row doesn't exist in the
    /// accessibility hierarchy until scrolled into view.
    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication, maxSwipes: Int = 8) {
        var swipes = 0
        while !(element.exists && element.isHittable), swipes < maxSwipes {
            app.swipeUp()
            swipes += 1
        }
    }

    /// Adds an Activity through the floating "+": the first tap opens it, a
    /// tap on it while open opens the wizard.
    private func openAddActivityFromTheFloatingPlus(in app: XCUIApplication) {
        let plus = app.buttons["floatingPlus"]
        XCTAssertTrue(plus.waitForExistence(timeout: 5), "the floating + is on the dashboard")
        plus.tap()
        XCTAssertTrue(app.buttons["floatingPlus.refresh"].waitForExistence(timeout: 3), "the first tap opens it")
        plus.tap()
    }

    // MARK: - Launch surface

    func testLaunchesDirectlyToDashboardWithNoGateOrTabBar() {
        let app = launchApp()

        XCTAssertTrue(app.staticTexts["headerTime"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.tabBars.count, 0, "no bottom tab bar (grill Q8)")
        XCTAssertFalse(app.buttons["Sign In"].exists)
        XCTAssertFalse(app.staticTexts["Sign In"].exists)
    }

    func testHeaderShowsCurrentConditionsAndGear() {
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE", "UITEST_LOCATION",
                                        "UITEST_APPEARANCE=light"])

        XCTAssertTrue(app.staticTexts["headerTime"].waitForExistence(timeout: 5))
        // Mock fixture's hours[0] = temp 24 / wind 10 / humidity 40 — header
        // renders from hours.first.
        XCTAssertTrue(app.staticTexts["10 km/h"].exists)
        XCTAssertTrue(app.staticTexts["40%"].exists)
        XCTAssertTrue(app.buttons["settingsGear"].exists, "top-right gear, not a sign-in button")
        assertHeaderNumeralSwap(app)
        attachScreenshot(app, named: "header-light")
    }

    /// Ruling 7: the temperature is the big numeral ("24°C" — the unit since
    /// fresh-eyes 18a) and the clock leads the meta line — on the
    /// wind/humidity row, below the numeral.
    private func assertHeaderNumeralSwap(_ app: XCUIApplication,
                                         file: StaticString = #filePath, line: UInt = #line) {
        let numeral = app.staticTexts["headerTemp"]
        let clock = app.staticTexts["headerTime"]
        let wind = app.staticTexts["10 km/h"]
        XCTAssertTrue(numeral.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertEqual(numeral.label, "24°C", "the numeral is the mock's temperature", file: file, line: line)
        XCTAssertFalse(clock.label.isEmpty, file: file, line: line)
        XCTAssertLessThan(abs(clock.frame.midY - wind.frame.midY), 2,
                          "the clock sits on the meta line with wind", file: file, line: line)
        // midY, not maxY: the numeral's accessibility frame includes its
        // 130pt scrim, which extends past the meta line by design.
        XCTAssertGreaterThan(clock.frame.minY, numeral.frame.midY,
                             "the meta line is below the numeral", file: file, line: line)
        XCTAssertLessThan(clock.frame.maxX, wind.frame.minX, "the clock leads the meta line", file: file, line: line)
    }

    // MARK: - Cards

    func testOneCardPerActivityInRequestOrderWithNoProBadge() {
        let app = launchApp()

        let cycling = app.buttons["card.cycling"]
        let fishing = app.buttons["card.fishing-lite"]
        XCTAssertTrue(cycling.waitForExistence(timeout: 5))
        XCTAssertTrue(fishing.exists)
        XCTAssertTrue(app.staticTexts["Cycling"].exists)
        XCTAssertTrue(app.staticTexts["Fishing Lite"].exists)
        XCTAssertLessThan(cycling.frame.minY, fishing.frame.minY, "cards render in request order")
        XCTAssertFalse(app.staticTexts["PRO"].exists, "no PRO badge anywhere")
    }

    /// Lane RETHINK card (Figma v2 `921:19890`): the ring captioned
    /// "Average", the hour integers under the bars, the verdict line under
    /// them in the verdict's tint ("No good time" on a null day), the week
    /// dots full width — and no Range pill.
    func testCardShowsAverageRingIntegersVerdictLineAndNoPill() {
        let app = launchApp()

        let card = app.buttons["card.cycling"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Cycling"].exists)
        XCTAssertFalse(app.staticTexts["rangeChip.cycling"].exists, "the Range pill is gone (ruling 04 a)")
        XCTAssertFalse(app.staticTexts["Best hours"].exists, "no Best hours words on the card")

        XCTAssertEqual(app.staticTexts["ringCaption.cycling"].label, "Average",
                       "the day score's user-facing name (ruling 03 a)")
        let line = app.staticTexts["verdictLine.cycling"]
        XCTAssertTrue(line.exists)
        XCTAssertEqual(line.label, "6 – 10am · Perfect")
        XCTAssertEqual(app.staticTexts["verdictLine.fishing-lite"].label, "No good time",
                       "a null day reads No good time (ruling 07 a)")

        // The integers sit under the bars and the verdict line under them.
        let integers = card.staticTexts.allElementsBoundByIndex.filter { Int($0.label) != nil && $0.frame.width > 0 }
        XCTAssertFalse(integers.isEmpty, "the hour integers are back under the bars")
        for integer in integers {
            XCTAssertLessThanOrEqual(integer.frame.maxY, line.frame.minY + 0.5,
                                     "the verdict line sits under the hour numbers")
        }

        // VoiceOver keeps the caption, the score and the verdict.
        XCTAssertEqual(app.otherElements["score.cycling"].label, "Average 86 out of 100, 6 – 10am · Perfect")
        XCTAssertEqual(app.otherElements["score.fishing-lite"].label, "Average 1 out of 100, No good time",
                       "a rating-null day still carries a real score (ADR-0011)")
        XCTAssertFalse(app.buttons["card.overlay.cycling"].exists, "no overlay while the hours are ahead")

        XCTAssertTrue(app.descendants(matching: .any)["weekDots.cycling"].exists)
        XCTAssertTrue(app.buttons["cardChevron.cycling"].exists)
        XCTAssertEqual(app.buttons["cardChevron.cycling"].label, "Hide week")
        XCTAssertFalse(app.buttons["gear.cycling"].exists, "no per-card gear")
    }

    /// Spec 05 chevron ruling: tap hides the dot row, the choice is
    /// remembered per card across launches, tap again shows it.
    func testCardChevronHidesTheWeekAndIsRememberedAcrossRelaunch() {
        var app = launchApp()

        let chevron = app.buttons["cardChevron.cycling"]
        XCTAssertTrue(chevron.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["weekDots.cycling"].exists)
        let expandedHeight = app.buttons["card.cycling"].frame.height
        chevron.tap()
        XCTAssertFalse(app.descendants(matching: .any)["weekDots.cycling"].waitForExistence(timeout: 1),
                       "the chevron hides the dot row")
        XCTAssertEqual(app.buttons["cardChevron.cycling"].label, "Show week")
        XCTAssertLessThan(app.buttons["card.cycling"].frame.height, expandedHeight,
                          "a collapsed card is shorter — no empty space left behind")
        XCTAssertTrue(app.descendants(matching: .any)["weekDots.fishing-lite"].exists,
                      "per card — the other card keeps its dots")

        // Relaunch WITHOUT UITEST_RESET — remembered.
        app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_SEED_LIVE", "UITEST_LOCATION"])
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["weekDots.cycling"].exists,
                       "the collapse survives relaunch")
        XCTAssertTrue(app.descendants(matching: .any)["weekDots.fishing-lite"].exists)

        app.buttons["cardChevron.cycling"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["weekDots.cycling"].waitForExistence(timeout: 2),
                      "tap again → the dots are back")
    }

    // MARK: - Navigation

    func testTappingCardOpensDetailAndBackReturns() {
        let app = launchApp()

        let card = app.buttons["card.cycling"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        tapCardBody(card)

        XCTAssertTrue(app.navigationBars["Cycling"].waitForExistence(timeout: 5), "detail uses the activity label as title")

        app.navigationBars["Cycling"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5), "back returns to the dashboard")
    }

    /// Rename from the detail page: the Name circle raises the alert with the
    /// current name; Save stores the trimmed, capitalised name and the page
    /// title and the card behind it show it.
    func testRenamingAnActivityFromItsPageUpdatesTheTitleAndTheCard() {
        let app = launchApp()
        let card = app.buttons["card.cycling"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        tapCardBody(card)

        let nameCircle = app.buttons["detail.editName"]
        XCTAssertTrue(nameCircle.waitForExistence(timeout: 5), "the Name circle on the detail page")
        nameCircle.tap()

        let alert = app.alerts["Rename Activity"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        let field = alert.textFields.firstMatch
        XCTAssertEqual(field.value as? String, "Cycling", "the field starts with the current name")
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "Cycling".count) + "  road bike ")
        alert.buttons["Save"].tap()

        XCTAssertTrue(app.navigationBars["Road bike"].waitForExistence(timeout: 5),
                      "the page title shows the saved name at once")
        app.navigationBars["Road bike"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["card.cycling"].label.contains("Road bike"), "the card shows the new name")
    }

    /// Save stays off while the name is empty, and cancelling keeps the name.
    func testSaveIsOffForAnEmptyNameInTheRenameAlert() {
        let app = launchApp()
        let card = app.buttons["card.cycling"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        tapCardBody(card)
        app.buttons["detail.editName"].tap()

        let alert = app.alerts["Rename Activity"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        let field = alert.textFields.firstMatch
        XCTAssertTrue(alert.buttons["Save"].isEnabled, "the current name can be saved")
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "Cycling".count))
        XCTAssertFalse(alert.buttons["Save"].isEnabled, "an empty name cannot be saved")

        alert.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Cycling"].waitForExistence(timeout: 5), "Cancel keeps the name")
    }

    /// Fresh-eyes note 16: a card's week dot opens the detail on THAT day,
    /// not today. Mock cycling day 2 is rating-null with score 1; day 0 is
    /// Perfect 86 — so the hero proves which day opened.
    func testCardWeekDotOpensTheDetailOnThatDay() {
        let app = launchApp()

        let dot = app.buttons["weekDots.cycling.2"]
        XCTAssertTrue(dot.waitForExistence(timeout: 5), "the card's data dots are buttons")
        XCTAssertTrue(dot.isHittable)
        dot.tap()

        XCTAssertTrue(app.navigationBars["Cycling"].waitForExistence(timeout: 5), "the detail opened")
        XCTAssertTrue(app.buttons["detail.weekDot.2"].isSelected, "the tapped day is the selected day")
        XCTAssertEqual(app.otherElements["detail.score"].label, "Average 1 out of 100, No good time",
                       "the hero reads the tapped day, not today")

        // A plain card tap (on the ring, away from the dots) still opens today.
        app.navigationBars["Cycling"].buttons.firstMatch.tap()
        let card = app.buttons["card.cycling"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        tapCardBody(card)
        XCTAssertTrue(app.buttons["detail.weekDot.0"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["detail.weekDot.0"].isSelected, "a card tap opens today")
    }

    func testGearOpensSettingsSheetAndDismisses() {
        let app = launchApp()

        let gear = app.buttons["settingsGear"]
        XCTAssertTrue(gear.waitForExistence(timeout: 5))
        gear.tap()

        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["settings.version"].exists, "the Version row")

        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["settingsGear"].waitForExistence(timeout: 5))
    }

    // MARK: - First launch (empty store → the Add-Activity hero)

    func testFirstLaunchShowsTheAddActivityHeroAndOpensTheWizard() {
        // The REAL first launch (no UITEST_SEED_LIVE): an empty store — the
        // approved Add-Activity hero card renders, no request is made, and
        // tapping it opens the wizard directly (no chooser, no templates).
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_LOCATION"])

        XCTAssertTrue(app.staticTexts["headerTime"].waitForExistence(timeout: 5), "the header still renders")
        let hero = app.buttons["addActivitiesButton"]
        XCTAssertTrue(hero.waitForExistence(timeout: 5), "the Add-Activity hero is the whole state")
        let message = app.staticTexts["firstLaunchMessage"]
        XCTAssertTrue(message.exists, "with its two-paragraph invitation copy")
        XCTAssertTrue(message.label.contains("for any activity you create."),
                      "the owner-approved wording (edited 2026-09-01, pre-archive)")
        XCTAssertEqual(cardCount(in: app), 0, "an empty store never rates — no request, no cards")
        attachScreenshot(app, named: "first-launch-glass")
        // The mock answers success, so "Weather Unavailable" could never show
        // here; the rating-call probe is what proves no request was made.
        let launchFetchCount = probe("uitest.fetchCount", in: app)
        XCTAssertTrue(launchFetchCount.waitForExistence(timeout: 5))
        XCTAssertTrue(valueStays(launchFetchCount, "0", for: 1.5), "an empty store makes no rating request")
        XCTAssertFalse(app.staticTexts["Weather Unavailable"].exists, "and it is not an error")
        XCTAssertFalse(app.staticTexts["headerTemp"].exists,
                       "no fabricated or placeholder weather while nothing is live")

        hero.tap()
        XCTAssertTrue(app.textFields["editor.name"].waitForExistence(timeout: 5),
                      "the hero opens the wizard directly — the template chooser is gone")
    }

    // MARK: - Error state

    func testServerFailureShowsErrorState() {
        // UITEST_LOCATION matters here: without a resolvable location, the
        // no-location state wins and the failing API is never called — the
        // store must be seeded LIVE or no request happens at all.
        let app = launchApp(arguments: ["UITEST_MOCK_FAILURE", "UITEST_RESET", "UITEST_SEED_LIVE", "UITEST_LOCATION"])

        XCTAssertTrue(app.staticTexts["Weather Unavailable"].waitForExistence(timeout: 5),
                      "provider failure renders the ContentUnavailableView error state")
        XCTAssertFalse(app.buttons["card.cycling"].exists)
    }

    // MARK: - Editor wizard flows (the floating + straight into the wizard)

    func testFloatingPlusSitsOverTheListAndOpensTheWizardOnItsSecondTap() {
        let app = launchApp()

        let plus = app.buttons["floatingPlus"]
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))
        XCTAssertTrue(plus.waitForExistence(timeout: 5), "the floating + is there without scrolling")
        XCTAssertEqual(plus.label, "Add Activity")
        XCTAssertEqual(plus.value as? String, "Closed")
        XCTAssertGreaterThanOrEqual(plus.frame.height, 56, "the approved 56pt disc")
        XCTAssertGreaterThanOrEqual(plus.frame.width, 56)
        plus.tap()
        XCTAssertFalse(app.textFields["editor.name"].waitForExistence(timeout: 1),
                       "the first tap only opens the button")
        plus.tap()

        XCTAssertTrue(app.textFields["editor.name"].waitForExistence(timeout: 5),
                      "the second tap opens the wizard directly — no template chooser in between")
    }

    func testAddFromScratchWalksTheGatedWizard() {
        let app = launchApp()
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))
        app.swipeUp()
        openAddActivityFromTheFloatingPlus(in: app)

        let next = app.buttons["editor.nextStep"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertFalse(next.isEnabled, "empty name + sentinel icon → step 1 incomplete")
        XCTAssertFalse(app.buttons["editor.back"].exists, "no Back on the first step")
        XCTAssertFalse(app.buttons["editor.tab.0"].exists, "the tab strip is gone — a progress bar instead")

        let nameField = app.textFields["editor.name"]
        nameField.tap()
        nameField.typeText("Padel")
        XCTAssertFalse(next.isEnabled, "a name alone is not enough — an icon must be chosen (the sentinel is gated)")
        XCTAssertEqual(app.staticTexts["editor.nameIconGate"].label, "Pick an icon too.",
                       "fresh-eyes 10a: the silent icon gate says why Next is off")

        // From scratch the first category (Sports) starts open.
        let icon = app.buttons["icon.figure.tennis"]
        scrollTo(icon, in: app)
        icon.tap()
        XCTAssertTrue(next.isEnabled, "name + icon completes the Name step")
        XCTAssertFalse(app.staticTexts["editor.nameIconGate"].exists, "the hint goes once an icon is chosen")
        next.tap()

        // Metrics: one tap picks and opens the tile to its slider.
        let metric = app.buttons["metric.temp"]
        XCTAssertTrue(metric.waitForExistence(timeout: 5))
        XCTAssertFalse(next.isEnabled, "no metric picked yet")
        metric.tap()
        XCTAssertFalse(next.isEnabled, "one metric is not enough (owner ruling 2026-11-11)")
        XCTAssertTrue(app.staticTexts["editor.metricsGate"].exists, "the hint line under the grid")

        // The tap-the-label exact-entry path.
        app.buttons["editor.value.temp"].tap()
        let minField = app.textFields["editor.min.temp"]
        XCTAssertTrue(minField.waitForExistence(timeout: 5))
        XCTAssertEqual(minField.value as? String, "15", "the preset min prefills the field")
        minField.tap()
        minField.typeText("\n")
        let moon = app.buttons["metric.moon"]
        scrollTo(moon, in: app)
        moon.tap()
        XCTAssertTrue(next.isEnabled, "two picks, the presets parse — zero typing")
        XCTAssertFalse(app.staticTexts["editor.metricsGate"].exists, "the hint goes once the gate is met")
        next.tap()

        // Priority: Next stays off until one tile is pressed.
        let priority = app.buttons["editor.priority.temp"]
        XCTAssertTrue(priority.waitForExistence(timeout: 5))
        XCTAssertFalse(next.isEnabled, "Press at least one.")
        XCTAssertTrue(app.staticTexts["editor.priorityGate"].exists)
        priority.tap()
        XCTAssertTrue(priority.isSelected)
        XCTAssertTrue(next.isEnabled)
        next.tap()

        // Range: both wheels; an untouched prefill takes warn-then-proceed.
        XCTAssertTrue(app.pickers["editor.startHour"].waitForExistence(timeout: 5),
                      "both hour wheels render on entry")
        XCTAssertTrue(app.pickers["editor.endHour"].exists)
        XCTAssertTrue(next.isEnabled, "the warning path keeps Next enabled")
        next.tap()
        XCTAssertTrue(app.staticTexts["editor.rangeWarning"].waitForExistence(timeout: 5),
                      "first press shows the skip warning exactly once")
        next.tap()

        // Review: the reveal, then Save.
        let save = app.buttons["editor.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5), "second press proceeds to Review")
        XCTAssertTrue(app.staticTexts["editor.reviewTitle"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["editor.reviewTitle"].label, "Your new activity",
                       "not the first Activity — the seeded store already has two")
        attachScreenshot(app, named: "wizard-review-reveal")
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(app.staticTexts["Padel"].waitForExistence(timeout: 5),
                      "the scratch-built card renders with its confirmed hours")

        // What was saved is the whole Activity, not a hollow one: its detail
        // is rated and shows exactly the two picked metrics.
        let padelCard = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'card.' AND label CONTAINS 'Padel'")).firstMatch
        scrollTo(padelCard, in: app)
        tapCardBody(padelCard)
        XCTAssertTrue(app.navigationBars["Padel"].waitForExistence(timeout: 5), "the new card opens its detail")
        XCTAssertTrue(app.otherElements["detail.score"].waitForExistence(timeout: 5), "the new Activity is rated")
        app.buttons["detail.modeSwitch.explore"].tap()
        XCTAssertTrue(app.otherElements["detail.metric.temp"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.otherElements["detail.metric.moon"].exists)
        let metricCards = app.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH 'detail.metric.'"))
        XCTAssertEqual(metricCards.count, 2, "one card per picked metric")
    }

    /// Owner ruling 49: at the soft cap, adding from the open floating "+"
    /// raises the limit alert "You can have up to 10 Activities.", whose
    /// message is "Delete one to add another." OK opens no wizard and the
    /// list stays full. The app starts with ten stored Activities
    /// (`UITEST_SEED_AT_CAP`) rather than filling the list through the
    /// wizard; below the cap, the same tap opening the wizard is
    /// `testFloatingPlusSitsOverTheListAndOpensTheWizardOnItsSecondTap`.
    func testAtTheSoftCapAddingRaisesTheLimitAlert() {
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_AT_CAP", "UITEST_LOCATION"])
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))

        let plus = app.buttons["floatingPlus"]
        XCTAssertTrue(plus.waitForExistence(timeout: 5), "the floating + is still there at the cap")
        plus.tap()
        XCTAssertTrue(app.buttons["floatingPlus.refresh"].waitForExistence(timeout: 3))
        attachElementScreenshot(plus.screenshot(), named: "floating-plus-at-cap-before-tap")

        plus.tap()

        let limitAlert = app.alerts["You can have up to 10 Activities."]
        XCTAssertTrue(limitAlert.waitForExistence(timeout: 5), "a tap at the cap raises the limit alert")
        XCTAssertTrue(limitAlert.staticTexts["Delete one to add another."].exists, "with the ruled second line")
        XCTAssertEqual(limitAlert.buttons.count, 1)
        limitAlert.buttons["OK"].tap()

        XCTAssertTrue(limitAlert.waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.textFields["editor.name"].waitForExistence(timeout: 2), "OK opens no wizard")
        // Still 10 Activities. The list is lazy, so not every card exists
        // on screen: a second add attempt raising the alert again proves the
        // list is still full.
        XCTAssertGreaterThanOrEqual(cardCount(in: app), 1, "the list still shows its cards")
        plus.tap()
        XCTAssertTrue(app.buttons["floatingPlus.refresh"].waitForExistence(timeout: 3))
        plus.tap()
        XCTAssertTrue(limitAlert.waitForExistence(timeout: 5), "still at the cap: the alert comes again")
        limitAlert.buttons["OK"].tap()
        attachElementScreenshot(plus.screenshot(), named: "floating-plus-at-cap-after-alert")
    }

    func testBackWalksTheStepsAndKeepsTheDraft() {
        let app = launchApp()
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))
        app.swipeUp()
        openAddActivityFromTheFloatingPlus(in: app)

        let nameField = app.textFields["editor.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText("Padel")
        let icon = app.buttons["icon.figure.tennis"]
        scrollTo(icon, in: app)
        icon.tap()
        app.buttons["editor.nextStep"].tap()
        XCTAssertTrue(app.buttons["metric.temp"].waitForExistence(timeout: 5))
        app.buttons["metric.temp"].tap()

        app.buttons["editor.back"].tap()
        XCTAssertTrue(nameField.waitForExistence(timeout: 5), "Back returns to the Name step")
        XCTAssertEqual(nameField.value as? String, "Padel", "the draft survives the walk back")
        app.buttons["editor.nextStep"].tap()
        XCTAssertTrue(app.buttons["metric.temp"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["metric.temp"].isSelected, "the pick survives too")
        app.buttons["editor.cancel"].tap()
    }

    func testMetricTileOpensAndThePriorityStepPresses() {
        // Owner rulings 2026-11-11: "Show only" is gone — Metrics picks what
        // shows, the Priority step presses what matters most.
        let app = launchApp()
        openEditorFromDetail("cycling", in: app)

        // Edit metrics lands on Metrics with the first numeric pick open.
        let temp = app.buttons["metric.temp"]
        XCTAssertTrue(temp.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["editor.value.temp"].exists, "the opened tile shows its slider")
        XCTAssertFalse(app.buttons["editor.showOnly.temp"].exists, "no Show only anywhere")

        temp.tap()
        XCTAssertFalse(app.buttons["editor.value.temp"].exists, "tapping the open card's header unpicks it")
        temp.tap()
        XCTAssertTrue(app.buttons["editor.value.temp"].waitForExistence(timeout: 5),
                      "picking it again re-creates the preset and opens it")

        app.buttons["editor.nextStep"].tap()
        let tempPriority = app.buttons["editor.priority.temp"]
        let rainPriority = app.buttons["editor.priority.rainFall"]
        XCTAssertTrue(tempPriority.waitForExistence(timeout: 5))
        XCTAssertFalse(tempPriority.isSelected, "a fresh pick is not prioritised")
        XCTAssertTrue(rainPriority.isSelected, "Cycling's required rain threshold arrives pressed")
        XCTAssertTrue(app.staticTexts["editor.priorityExplainer"].exists)
        tempPriority.tap()
        XCTAssertTrue(tempPriority.isSelected)
        attachScreenshot(app, named: "wizard-priority")
        app.buttons["editor.cancel"].tap()
    }

    /// The owner's by-eye check of the Lane A screens (owner rulings
    /// 2026-11-11): every wizard step, the Review reveal, the opening and the
    /// dashboard, in light and in dark — screenshots only, the colours have no
    /// accessibility surface.
    func testLaneAScreensLightAndDark() {
        for appearance in ["light", "dark"] {
            let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE",
                                            "UITEST_LOCATION", "UITEST_APPEARANCE=\(appearance)",
                                            "UITEST_HOLD_OPENING"],
                                skipOpening: false)
            let splash = app.descendants(matching: .any)["opening.splash"]
            XCTAssertTrue(splash.waitForExistence(timeout: 5))
            // Held on its end frame (UITEST_HOLD_OPENING): circles + name.
            Thread.sleep(forTimeInterval: 6.5) // +1 s first-frame hold (POLISH item 5)
            XCTAssertTrue(splash.exists, "the held opening waits for a tap")
            attachScreenshot(app, named: "laneA-opening-\(appearance)")
            splash.tap()
            XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 8))
            assertAppearance(app, appearance)
            attachScreenshot(app, named: "laneA-dashboard-\(appearance)")

            app.swipeUp()
            openAddActivityFromTheFloatingPlus(in: app)
            let name = app.textFields["editor.name"]
            XCTAssertTrue(name.waitForExistence(timeout: 5))
            name.tap()
            name.typeText("Padel\n")
            let icon = app.buttons["icon.figure.tennis"]
            scrollTo(icon, in: app)
            icon.tap()
            Thread.sleep(forTimeInterval: 1) // springs settle
            attachScreenshot(app, named: "laneA-wizard-1-name-\(appearance)")
            app.buttons["editor.nextStep"].tap()
            XCTAssertTrue(app.buttons["metric.temp"].waitForExistence(timeout: 5))
            app.buttons["metric.temp"].tap()
            app.buttons["metric.windSpeed"].tap()
            app.buttons["metric.temp"].tap()
            Thread.sleep(forTimeInterval: 1) // springs settle
            attachScreenshot(app, named: "laneA-wizard-2-metrics-\(appearance)")
            app.buttons["editor.nextStep"].tap()
            XCTAssertTrue(app.buttons["editor.priority.temp"].waitForExistence(timeout: 5))
            app.buttons["editor.priority.temp"].tap()
            Thread.sleep(forTimeInterval: 1) // springs settle
            attachScreenshot(app, named: "laneA-wizard-3-priority-\(appearance)")
            app.buttons["editor.nextStep"].tap()
            XCTAssertTrue(app.pickers["editor.startHour"].waitForExistence(timeout: 5))
            Thread.sleep(forTimeInterval: 1) // springs settle
            attachScreenshot(app, named: "laneA-wizard-4-range-\(appearance)")
            app.buttons["editor.nextStep"].tap()
            app.buttons["editor.nextStep"].tap()
            XCTAssertTrue(app.buttons["editor.save"].waitForExistence(timeout: 5))
            sleep(2) // the reveal settles
            attachScreenshot(app, named: "laneA-wizard-5-review-\(appearance)")
            app.terminate()
        }
    }

    func testOpeningSequencePlaysOnColdLaunchAndATapSkipsIt() {
        let app = launchApp(skipOpening: false)
        let splash = app.descendants(matching: .any)["opening.splash"]
        XCTAssertTrue(splash.waitForExistence(timeout: 5), "a cold launch opens on the logo")
        attachScreenshot(app, named: "opening-splash")
        splash.tap()
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5),
                      "a tap hands over to the dashboard")
        XCTAssertTrue(splash.waitForNonExistence(timeout: 5))
    }

    /// Q2b (owner, 2026-11-12): the full opening plays on the first launch
    /// only — a later cold launch (no UITEST_RESET, so the "seen" stamp
    /// survives) fades straight into the app, no splash.
    func testTheOpeningPlaysOnTheFirstLaunchOnlyThenFades() {
        let first = launchApp(skipOpening: false)
        let splash = first.descendants(matching: .any)["opening.splash"]
        XCTAssertTrue(splash.waitForExistence(timeout: 5), "the first launch opens on the logo")
        splash.tap()
        XCTAssertTrue(first.buttons["card.cycling"].waitForExistence(timeout: 5))
        first.terminate()

        let second = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_SEED_LIVE", "UITEST_LOCATION"],
                               skipOpening: false)
        XCTAssertTrue(second.buttons["card.cycling"].waitForExistence(timeout: 5),
                      "a later launch fades straight into the dashboard")
        XCTAssertFalse(second.descendants(matching: .any)["opening.splash"].exists,
                       "no converge on a later launch")
        attachScreenshot(second, named: "opening-second-launch")
    }

    /// The hero's Report / Explore switch (lane RETHINK): Report by
    /// default, remembered per Activity across a pop and a re-open; the
    /// shipped "Average of … · tap an hour" caption and Avg/hour segment are
    /// gone.
    func testDetailModeSwitchIsRememberedPerActivity() {
        let app = launchApp()
        let card = app.buttons["card.cycling"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        tapCardBody(card)
        XCTAssertTrue(app.navigationBars["Cycling"].waitForExistence(timeout: 5))

        // Report: the verdict line, the strip and "Your hours".
        let report = app.buttons["detail.modeSwitch.report"]
        let explore = app.buttons["detail.modeSwitch.explore"]
        XCTAssertTrue(report.waitForExistence(timeout: 3))
        XCTAssertTrue(report.isSelected, "Report is the default")
        XCTAssertEqual(app.staticTexts["detail.verdictLine"].label, "6 – 10am · Perfect")
        XCTAssertEqual(app.staticTexts["detail.yourHours"].label, "Your hours 6 – 10am")
        XCTAssertFalse(app.buttons["detail.stepForward"].exists, "no hour pills in Report")
        XCTAssertFalse(app.staticTexts["detail.chipsCaption"].exists, "the chip caption is removed")
        XCTAssertFalse(app.buttons["detail.hourChipAvg"].exists, "the Avg/hour segment is removed")

        // Explore: the pills and the rows.
        explore.tap()
        XCTAssertTrue(app.buttons["detail.stepForward"].waitForExistence(timeout: 3))
        XCTAssertTrue(explore.isSelected)
        XCTAssertEqual(app.otherElements["detail.row.yourHours"].label, "Your hours, 6 – 10am, Average 86")
        XCTAssertEqual(app.otherElements["detail.row.bestHours"].label, "Best hours, 6 – 10am, Perfect")
        XCTAssertTrue(app.otherElements["detail.row.yourHours"].isSelected, "on the Range, Your hours is highlighted")
        XCTAssertFalse(app.otherElements["detail.row.lookingAt"].exists)

        // Remembered for Cycling …
        app.navigationBars["Cycling"].buttons.firstMatch.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        tapCardBody(card)
        XCTAssertTrue(app.buttons["detail.modeSwitch.explore"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["detail.modeSwitch.explore"].isSelected, "the choice is remembered")

        // … while Fishing Lite keeps its own default.
        app.navigationBars["Cycling"].buttons.firstMatch.tap()
        let fishing = app.buttons["card.fishing-lite"]
        XCTAssertTrue(fishing.waitForExistence(timeout: 5))
        tapCardBody(fishing)
        XCTAssertTrue(app.buttons["detail.modeSwitch.report"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["detail.modeSwitch.report"].isSelected, "per Activity, default Report")
    }

    /// The owner moves things by eye from these: Report and Explore, light
    /// and dark.
    func testDetailReportAndExploreScreensLightAndDark() {
        for appearance in ["light", "dark"] {
            let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE",
                                            "UITEST_LOCATION", "UITEST_APPEARANCE=\(appearance)"])
            let card = app.buttons["card.cycling"]
            XCTAssertTrue(card.waitForExistence(timeout: 5))
            assertAppearance(app, appearance)
            attachScreenshot(app, named: "rethink-card-\(appearance)")
            tapCardBody(card)
            XCTAssertTrue(app.buttons["detail.modeSwitch.report"].waitForExistence(timeout: 5))
            Thread.sleep(forTimeInterval: 1) // the push settles
            attachScreenshot(app, named: "rethink-report-\(appearance)")
            app.buttons["detail.modeSwitch.explore"].tap()
            Thread.sleep(forTimeInterval: 1)
            attachScreenshot(app, named: "rethink-explore-\(appearance)")
            app.buttons["detail.stepForward"].tap()
            XCTAssertTrue(app.otherElements["detail.row.lookingAt"].waitForExistence(timeout: 3))
            Thread.sleep(forTimeInterval: 1)
            attachScreenshot(app, named: "rethink-looking-at-\(appearance)")
            app.terminate()
        }
    }

    func testNameFieldWholeRowActivatesTheKeyboard() {
        // Device finding 2026-08-30: only the leading edge of the name row
        // focused the field — the whole row must raise the keyboard.
        let app = launchApp()
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))
        app.swipeUp()
        openAddActivityFromTheFloatingPlus(in: app)

        let nameField = app.textFields["editor.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5),
                      "tapping the trailing end of the row focuses the field")
        app.buttons["editor.cancel"].tap()
    }

    // MARK: - Edit + delete via the detail's circles (the card gear is gone)

    func testDetailEditDoorOpensEditorAndEditedLabelReflectsOnCard() {
        let app = launchApp()
        openEditorFromDetail("cycling", in: app)

        goBackToName(in: app)
        let nameField = app.textFields["editor.name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        XCTAssertEqual(nameField.value as? String, "Cycling", "edit mode pre-fills the existing Activity")

        nameField.tap()
        nameField.typeText(" Pro")
        // Edit mode: everything is pre-filled and the window exists — every
        // step passes its gate, so Next walks straight to Review.
        advanceToReview(in: app)
        let save = app.buttons["editor.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        // Owner ruling 2026-11-11: Review reveals the real dashboard card.
        XCTAssertTrue(app.descendants(matching: .any)["editor.reviewCard"].exists,
                      "the Review step shows the dashboard card")
        save.tap()

        // Back from the detail to the dashboard card.
        XCTAssertTrue(app.buttons["editor.save"].waitForNonExistence(timeout: 5), "the sheet closes")
        app.navigationBars.firstMatch.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5), "back on the dashboard")
        XCTAssertTrue(app.staticTexts["Cycling Pro"].waitForExistence(timeout: 5), "the card reflects the edit after refetch")
    }

    // MARK: - Build 10 (lane MANAGE): long-press menu, detail delete, gates

    /// Long-press a card → the system context menu (owner ruling 2026-11-11,
    /// superseding the 2026-10-06 "no long press"): View details opens the
    /// detail, Move ▸ Move Down reorders, Delete asks first — and none of it
    /// refetches (the launch fetch stays the only one).
    func testCardLongPressMenuViewsMovesAndDeletesWithoutARefetch() {
        let app = launchApp()
        let cycling = app.buttons["card.cycling"]
        let fishing = app.buttons["card.fishing-lite"]
        XCTAssertTrue(cycling.waitForExistence(timeout: 5))
        let fetchCount = app.descendants(matching: .any)["uitest.fetchCount"]
        XCTAssertTrue(waitForSwitchValue(fetchCount, "1"))

        cycling.press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["View details"].waitForExistence(timeout: 5), "the menu is up")
        XCTAssertTrue(app.buttons["Move"].exists)
        XCTAssertTrue(app.buttons["Delete"].exists)
        attachScreenshot(app, named: "manage-card-menu")
        app.buttons["View details"].tap()
        XCTAssertTrue(app.navigationBars["Cycling"].waitForExistence(timeout: 5), "View details opens the detail")
        app.navigationBars.firstMatch.buttons.firstMatch.tap()

        XCTAssertTrue(cycling.waitForExistence(timeout: 5))
        XCTAssertLessThan(cycling.frame.minY, fishing.frame.minY, "seeded order: Cycling first")
        cycling.press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["Move"].waitForExistence(timeout: 5))
        app.buttons["Move"].tap()
        XCTAssertTrue(app.buttons["Move Down"].waitForExistence(timeout: 5))
        app.buttons["Move Down"].tap()
        XCTAssertTrue(waitUntil(timeout: 5) { cycling.frame.minY > fishing.frame.minY },
                      "Move Down puts Cycling under Fishing")

        fishing.press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 5))
        app.buttons["Delete"].tap()
        let confirm = app.buttons["card.confirmDelete"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Delete asks first")
        confirm.tap()
        XCTAssertTrue(fishing.waitForNonExistence(timeout: 5), "the deleted card is gone")
        XCTAssertTrue(cycling.exists)
        // A refetch would land a moment after the card goes: wait it out.
        XCTAssertTrue(valueStays(fetchCount, "1", for: 1.5), "no refetch after the delete")
        XCTAssertEqual(fetchCount.value as? String, "1", "reorder and delete never refetch")
    }

    /// Delete from the detail: the editor's words, confirmed, then home. The
    /// add-metric tile sits last in the grid and opens the wizard on Metrics.
    func testDetailDeleteConfirmsThenPopsHome() {
        let app = launchApp()
        let card = app.buttons["card.cycling"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        tapCardBody(card)

        let addMetric = app.buttons["detail.addMetric"]
        scrollTo(addMetric, in: app)
        XCTAssertTrue(addMetric.waitForExistence(timeout: 5), "the add-metric tile ends the grid")
        addMetric.tap()
        XCTAssertTrue(app.buttons["metric.temp"].waitForExistence(timeout: 5), "it opens the wizard on Metrics")
        app.buttons["editor.cancel"].tap()

        let delete = app.buttons["detail.delete"]
        scrollTo(delete, in: app)
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        let confirm = app.buttons["detail.confirmDelete"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Delete asks first")
        attachScreenshot(app, named: "manage-detail-delete-confirm")
        confirm.tap()

        XCTAssertTrue(app.buttons["card.fishing-lite"].waitForExistence(timeout: 5), "back on the dashboard")
        XCTAssertFalse(app.buttons["card.cycling"].exists, "the deleted card is gone")
    }

    /// The two-metric minimum (owner ruling 2026-11-11): one pick keeps Next
    /// off with the hint under the grid; the second turns it on.
    func testMetricsStepNeedsTwoMetrics() {
        let app = launchApp()
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))
        app.swipeUp()
        openAddActivityFromTheFloatingPlus(in: app)
        let name = app.textFields["editor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Padel\n")
        let icon = app.buttons["icon.figure.tennis"]
        scrollTo(icon, in: app)
        icon.tap()
        let next = app.buttons["editor.nextStep"]
        next.tap()

        XCTAssertTrue(app.buttons["metric.temp"].waitForExistence(timeout: 5))
        let hint = app.staticTexts["editor.metricsGate"]
        XCTAssertTrue(hint.exists, "the hint shows before the gate is met")
        XCTAssertEqual(hint.label, "Pick at least two")
        app.buttons["metric.temp"].tap()
        XCTAssertFalse(next.isEnabled, "one metric keeps Next off")
        XCTAssertTrue(hint.exists)
        let wind = app.buttons["metric.windSpeed"]
        scrollTo(wind, in: app)
        wind.tap()
        XCTAssertTrue(next.isEnabled, "two metrics turn Next on")
        XCTAssertFalse(hint.exists, "the hint goes once the gate is met")
        app.buttons["editor.cancel"].tap()
    }

    /// Fresh-eyes row 13a (owner 2026-11-12): ✕ on a clean draft closes at
    /// once; on a changed one the stock dialog asks first.
    func testWizardCancelAsksOnlyWhenTheDraftChanged() {
        let app = launchApp()
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))
        app.swipeUp()
        openAddActivityFromTheFloatingPlus(in: app)
        let cancel = app.buttons["editor.cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5), "a clean draft closes without asking")

        openAddActivityFromTheFloatingPlus(in: app)
        let name = app.textFields["editor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Padel")
        cancel.tap()
        let discard = app.buttons["editor.confirmDiscard"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 5), "a changed draft asks first")
        XCTAssertTrue(app.staticTexts["Discard this activity?"].exists)
        attachScreenshot(app, named: "wizard-discard-dialog")
        discard.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5), "Discard closes the wizard")
        // A save would land as a card a moment after the sheet closes.
        XCTAssertFalse(app.staticTexts["Padel"].waitForExistence(timeout: 2), "nothing was saved")
    }

    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return condition()
    }

    func testDeletingLastActivityLandsTheAddHeroNotADeadEnd() {
        let app = launchApp()
        openEditorFromDetail("cycling", in: app)
        // Delete lives on the Review step — edit mode walks there with Next.
        advanceToReview(in: app)
        scrollTo(app.buttons["editor.delete"], in: app)
        XCTAssertTrue(app.buttons["editor.delete"].waitForExistence(timeout: 5))
        app.buttons["editor.delete"].tap()
        // confirmationDialog buttons surface twice in the hierarchy — firstMatch disambiguates
        XCTAssertTrue(app.buttons["editor.confirmDelete"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["editor.confirmDelete"].firstMatch.tap()

        // The deleted Activity's detail pops itself — back on the dashboard.
        XCTAssertTrue(app.buttons["card.fishing-lite"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["card.cycling"].exists, "deleted card is gone")

        openEditorFromDetail("fishing-lite", in: app)
        advanceToReview(in: app)
        scrollTo(app.buttons["editor.delete"], in: app)
        XCTAssertTrue(app.buttons["editor.delete"].waitForExistence(timeout: 5))
        app.buttons["editor.delete"].tap()
        // confirmationDialog buttons surface twice in the hierarchy — firstMatch disambiguates
        XCTAssertTrue(app.buttons["editor.confirmDelete"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["editor.confirmDelete"].firstMatch.tap()

        // Deleting the last Activity lands the Add-Activity hero — nothing
        // re-seeds (the template showcase is gone), and the hero keeps the
        // standing next action so it is never a dead end.
        XCTAssertTrue(app.buttons["card.fishing-lite"].waitForNonExistence(timeout: 5),
                      "the deleted card is gone")
        XCTAssertTrue(app.buttons["addActivitiesButton"].waitForExistence(timeout: 5),
                      "the emptied store shows the Add-Activity hero, not a dead end")
        XCTAssertTrue(app.staticTexts["firstLaunchMessage"].exists)
        XCTAssertEqual(cardCount(in: app), 0)
    }

    // MARK: - Persistence across relaunch

    func testAuthoredListPersistsAcrossRelaunch() {
        // Delete one of the two seeded activities…
        var app = launchApp()
        openEditorFromDetail("cycling", in: app)
        advanceToReview(in: app)
        scrollTo(app.buttons["editor.delete"], in: app)
        XCTAssertTrue(app.buttons["editor.delete"].waitForExistence(timeout: 5))
        app.buttons["editor.delete"].tap()
        XCTAssertTrue(app.buttons["editor.confirmDelete"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["editor.confirmDelete"].firstMatch.tap()
        XCTAssertTrue(app.buttons["card.cycling"].waitForNonExistence(timeout: 5))

        app.terminate()
        // No RESET and no SEED_LIVE — the persisted authored list must feed
        // the relaunch on its own.
        app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_LOCATION"])

        XCTAssertTrue(app.buttons["card.fishing-lite"].waitForExistence(timeout: 5),
                      "the surviving Activity feeds the relaunch")
        XCTAssertFalse(app.buttons["card.cycling"].exists,
                       "the authored list (not any seed) survives a relaunch — the deletion sticks")
    }

    func testCachedLastResolvedFeedsARelaunchWithNothingElse() {
        // First run: place a city so a successful rating persists the cache…
        var app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE"])
        let place = app.buttons["placeLocationButton"]
        XCTAssertTrue(place.waitForExistence(timeout: 5))
        place.tap()
        pickCity("Dubai Marina", in: app)
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))
        XCTAssertTrue(waitForSwitchValue(probe("uitest.lastCoordinates", in: app), Self.pickedCityCoordinates),
                      "the picked city's coordinates are what was rated")

        // …then clear home, so on relaunch only the cache can feed the chain.
        openLocationScreenFromSettings(in: app)
        XCTAssertTrue(waitForLocationStatus("Home: Dubai Marina", in: app))
        openCitySearchFromLocationScreen(in: app)
        let clear = app.buttons["cityPicker.useCurrent"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        clear.tap()
        XCTAssertTrue(app.navigationBars["Location"].waitForExistence(timeout: 5),
                      "choosing the current location leaves the search")
        XCTAssertFalse(waitForLocationStatus("Home: Dubai Marina", in: app, timeout: 1),
                       "the home is really cleared before Settings closes")
        closeLocationScreen(in: app)
        app.buttons["Done"].tap()

        app.terminate()
        app = launchApp(arguments: ["UITEST_MOCK_SUCCESS"]) // no RESET, no UITEST_LOCATION

        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5),
                      "a previously successful location renders real data on a bare relaunch")
        XCTAssertTrue(waitForSwitchValue(probe("uitest.lastCoordinates", in: app), Self.pickedCityCoordinates),
                      "the cached location is what is rated")
        XCTAssertTrue(waitForHeaderName("DUBAI MARINA", in: app), "the cached name labels the header")
        XCTAssertFalse(app.buttons["enableLocationButton"].exists, "not the empty state")
    }

    // MARK: - Home location

    /// Searches the city picker (as-you-type — no Search button) and taps the
    /// first mock result. The picker sheet must already be on screen.
    private func pickCity(_ name: String, in app: XCUIApplication) {
        let search = app.textFields["cityPicker.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText(name)
        let result = app.buttons["cityPicker.result.0"]
        XCTAssertTrue(result.waitForExistence(timeout: 5), "the (mock) geocoder returns a debounced result")
        result.tap()
    }


    // MARK: Location screen helpers

    /// Settings, then its Home row: the Location screen is pushed as a page
    /// of Settings (owner, 19 December).
    private func openLocationScreenFromSettings(in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["settingsGear"].waitForExistence(timeout: 5))
        app.buttons["settingsGear"].tap()
        app.openSettingsRow("settings.row.home")
        XCTAssertTrue(app.navigationBars["Location"].waitForExistence(timeout: 5),
                      "the Home row opens the Location screen")
    }

    /// The status card's spoken label, e.g. "Location: Off" or "Home: Paris".
    private func locationStatusCard(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["location.status"]
    }

    /// Waits until the status card reads `expectedLabel` (it changes live).
    private func waitForLocationStatus(_ expectedLabel: String, in app: XCUIApplication,
                                       timeout: TimeInterval = 5) -> Bool {
        let predicate = NSPredicate(format: "label == %@", expectedLabel)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: locationStatusCard(in: app))
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// The main screen's top line, whatever its element type: a button when
    /// it opens the Location screen, plain text otherwise.
    private func headerLocationLine(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["headerLocation"]
    }

    /// Waits until the top line reads exactly `expectedName` (upper case, as
    /// shown). Any other name, or a second "headerLocation" element, fails.
    private func waitForHeaderName(_ expectedName: String, in app: XCUIApplication,
                                   timeout: TimeInterval = 5) -> Bool {
        let predicate = NSPredicate(format: "label == %@", expectedName)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: headerLocationLine(in: app))
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// Taps whichever action the Location screen offers ("Change location"
    /// or "Choose location"); the city search is pushed.
    private func openCitySearchFromLocationScreen(in app: XCUIApplication) {
        let action = app.buttons.matching(NSPredicate(
            format: "identifier == 'location.change' OR identifier == 'location.choose'")).firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        action.tap()
        XCTAssertTrue(app.navigationBars["Set Location"].waitForExistence(timeout: 5))
    }

    /// Leaves the Location page of Settings through the back arrow. The page
    /// has no ✕: that belongs to the sheet opened from the main screen.
    private func closeLocationScreen(in app: XCUIApplication) {
        XCTAssertFalse(app.buttons["location.close"].exists, "the page inside Settings has no ✕")
        app.navigationBars["Location"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
    }

    /// Settings, Home row, "Change location", pick a city, back on the
    /// Location screen with the new home shown.
    private func setHomeThroughSettings(_ name: String, in app: XCUIApplication) {
        openLocationScreenFromSettings(in: app)
        openCitySearchFromLocationScreen(in: app)
        pickCity(name, in: app)
        XCTAssertTrue(waitForLocationStatus("Home: \(name)", in: app), "home location is set")
    }

    func testHomeLocationPersistsAcrossRelaunchAndClears() {
        var app = launchApp()
        setHomeThroughSettings("Dubai Marina", in: app)
        closeLocationScreen(in: app)
        app.buttons["Done"].tap()

        app.terminate()
        app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_LOCATION"]) // no RESET
        XCTAssertTrue(app.buttons["settingsGear"].waitForExistence(timeout: 5))
        XCTAssertTrue(waitForSwitchValue(probe("uitest.lastCoordinates", in: app), Self.pickedCityCoordinates),
                      "the home, not the GPS fix, is what is rated")
        openLocationScreenFromSettings(in: app)
        XCTAssertTrue(waitForLocationStatus("Home: Dubai Marina", in: app), "home location survives a relaunch")

        openCitySearchFromLocationScreen(in: app)
        app.buttons["cityPicker.useCurrent"].tap()
        XCTAssertTrue(waitForLocationStatus("Location: Current location", in: app), "clearing returns to GPS")
        closeLocationScreen(in: app)
        app.buttons["Done"].tap()
        XCTAssertTrue(waitForSwitchValue(probe("uitest.lastCoordinates", in: app), Self.gpsFixCoordinates),
                      "with home cleared the GPS fix is what is rated")
    }

    /// Note 4: the search field is focused on open (no extra tap) and every
    /// result the geocoder returns is listed — not just the first.
    func testCityPickerFocusesSearchAndListsEveryResult() {
        let app = launchApp()
        openLocationScreenFromSettings(in: app)
        openCitySearchFromLocationScreen(in: app)

        let search = app.textFields["cityPicker.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        let focused = NSPredicate(format: "hasKeyboardFocus == true")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: focused, evaluatedWith: search)], timeout: 5),
                       .completed, "the search field is focused on open")
        search.typeText("Springfield")

        XCTAssertTrue(app.buttons["cityPicker.result.0"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["cityPicker.result.1"].exists, "the second result is listed too")
    }

    /// Notes 3 + 8: with location denied, the Location screen never claims
    /// the phone's position is in use, and "Use current location" can't wipe
    /// a picked city it could not replace (the row offers "Open Settings" instead).
    func testLocationScreenIsHonestWhenLocationIsDenied() {
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE",
                                        "UITEST_LOCATION_DENIED"])
        openLocationScreenFromSettings(in: app)
        XCTAssertTrue(waitForLocationStatus("Location: Off", in: app), "denied + no city reads the truth")

        openCitySearchFromLocationScreen(in: app)
        pickCity("Dubai Marina", in: app)
        XCTAssertTrue(waitForLocationStatus("Home: Dubai Marina", in: app))

        openCitySearchFromLocationScreen(in: app)
        let useCurrent = app.buttons["cityPicker.useCurrent"]
        XCTAssertTrue(useCurrent.waitForExistence(timeout: 5))
        // Denied: the row says why and offers the system Settings. It is not
        // tapped here, because that would leave the app under test.
        XCTAssertTrue(useCurrent.label.contains("Off"), "the row says location is off")
        XCTAssertTrue(useCurrent.label.contains("Open Settings"), "the row offers the system Settings")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(waitForLocationStatus("Home: Dubai Marina", in: app), "the picked city survives the tap")
    }

    /// Criterion 7: the status card is read each time. With the permission on,
    /// a picked city and then the phone's position again. (The denied half,
    /// "Off" then a picked city, is `testLocationScreenIsHonestWhenLocationIsDenied`:
    /// the stubbed permission cannot change mid-run, and "Use current location"
    /// must stay refused while denied.)
    func testLocationScreenFollowsPickedCityThenCurrentLocation() {
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE",
                                        "UITEST_LOCATION"])
        openLocationScreenFromSettings(in: app)
        XCTAssertTrue(waitForLocationStatus("Location: Current location", in: app))

        openCitySearchFromLocationScreen(in: app)
        pickCity("Dubai Marina", in: app)
        XCTAssertTrue(waitForLocationStatus("Home: Dubai Marina", in: app))

        openCitySearchFromLocationScreen(in: app)
        app.buttons["cityPicker.useCurrent"].tap()
        XCTAssertTrue(waitForLocationStatus("Location: Current location", in: app))
    }

    /// The main screen's top line opens the Location screen.
    func testTappingTheTopLineOpensTheLocationScreen() {
        let app = launchApp()
        let topLine = app.buttons["headerLocation"]
        XCTAssertTrue(topLine.waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "headerLocation").count, 1,
                       "VoiceOver meets the top line once: no hidden measuring copy carries its identifier")
        XCTAssertEqual(topLine.label, "CURRENT LOCATION")
        topLine.tap()
        XCTAssertTrue(app.navigationBars["Location"].waitForExistence(timeout: 5))
        XCTAssertTrue(waitForLocationStatus("Location: Current location", in: app))
    }

    // MARK: - No-location onboarding

    func testNoLocationShowsSkeletonsAndCTAsWithNoWeather() {
        // No UITEST_LOCATION: the provider never resolves. Seeded LIVE
        // because the first launch is the Add-Activity hero — no-location
        // surfaces once a confirmed range makes a fetch worth attempting.
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE"])

        XCTAssertTrue(app.buttons["enableLocationButton"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["placeLocationButton"].exists)
        XCTAssertTrue(waitForHeaderName("NO LOCATION", in: app), "the header is honest about the missing location")
        // Note 13: one grayed placeholder per authored activity, named — the
        // seed has two, so exactly two, each carrying its activity's name.
        XCTAssertTrue(app.otherElements["skeletonCard.cycling"].exists, "grayed skeleton cards render (spec §2)")
        XCTAssertTrue(app.otherElements["skeletonCard.fishing-lite"].exists)
        XCTAssertEqual(app.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH 'skeletonCard.'")).count, 2)
        XCTAssertEqual(app.otherElements["skeletonCard.cycling"].label, "Cycling")
        XCTAssertEqual(app.otherElements["skeletonCard.fishing-lite"].label, "Fishing Lite")
        XCTAssertEqual(cardCount(in: app), 0, "no rated cards")
        XCTAssertFalse(app.staticTexts["headerTemp"].exists,
                       "the header's weather rows are gone entirely — not just showing placeholders")
    }

    func testLiveActivitiesWithLocationDeniedShowTheSameEmptyState() {
        // A TRUE fresh install shows the Add-Activity hero (location not
        // yet needed), so the denied case is pinned with live activities. The
        // provider reports .denied with no fix — the CTA would deep-link to
        // system Settings (not provable hermetically), but the honest empty
        // state must render.
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE", "UITEST_LOCATION_DENIED"])

        XCTAssertTrue(app.buttons["enableLocationButton"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["placeLocationButton"].exists)
        XCTAssertTrue(waitForHeaderName("NO LOCATION", in: app))
        XCTAssertEqual(cardCount(in: app), 0, "no weather data shown")
        XCTAssertFalse(app.staticTexts["headerTemp"].exists)
    }

    // MARK: - Issue #19: the empty first screen's way forward

    func testDeniedEmptyFirstScreenOffersBothLocationButtons() {
        // A TRUE first launch (no Activity) with location denied: the hero
        // stays, and the two no-location CTAs sit under it.
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_LOCATION_DENIED"])

        XCTAssertTrue(app.buttons["addActivitiesButton"].waitForExistence(timeout: 5), "the Add-Activity hero")
        XCTAssertTrue(app.buttons["enableLocationButton"].waitForExistence(timeout: 5),
                      "denied with no Activity → Enable Location under the hero")
        XCTAssertTrue(app.buttons["placeLocationButton"].exists, "and Place your own location")
        XCTAssertTrue(waitForHeaderName("NO LOCATION", in: app), "the header stays honest")
        attachScreenshot(app, named: "first-launch-denied")
    }

    func testPlacingOwnLocationFromTheEmptyFirstScreenNamesTheHeader() {
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_LOCATION_DENIED"])

        let place = app.buttons["placeLocationButton"]
        XCTAssertTrue(place.waitForExistence(timeout: 5))
        place.tap()
        pickCity("Dubai Marina", in: app)

        XCTAssertTrue(waitForHeaderName("DUBAI MARINA", in: app), "the picked city names the header")
        XCTAssertFalse(app.buttons["placeLocationButton"].exists, "a resolved location retires the buttons")
        XCTAssertFalse(app.buttons["enableLocationButton"].exists)
        XCTAssertTrue(app.buttons["addActivitiesButton"].exists, "still the empty first screen")
    }

    func testPreGrantedEmptyFirstScreenNamesTheLocationWithNoButtons() {
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_LOCATION"])

        XCTAssertTrue(app.buttons["addActivitiesButton"].waitForExistence(timeout: 5))
        XCTAssertTrue(waitForHeaderName("CURRENT LOCATION", in: app),
                      "granted with a fix → the header names the location (#19)")
        XCTAssertNotEqual(headerLocationLine(in: app).label, "NO LOCATION")
        XCTAssertFalse(app.buttons["enableLocationButton"].exists, "no way forward needed")
        XCTAssertFalse(app.buttons["placeLocationButton"].exists)
        attachScreenshot(app, named: "first-launch-granted")
    }

    func testPlacingOwnLocationLoadsRatings() {
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE"])

        let place = app.buttons["placeLocationButton"]
        XCTAssertTrue(place.waitForExistence(timeout: 5))
        place.tap()
        pickCity("Dubai Marina", in: app)

        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5),
                      "picking a city rates immediately — the home-change sink refetches")
        XCTAssertTrue(waitForHeaderName("DUBAI MARINA", in: app), "the picked city names the header")
        XCTAssertTrue(waitForSwitchValue(probe("uitest.lastCoordinates", in: app), Self.pickedCityCoordinates),
                      "the picked city's coordinates are what was rated")
    }

    // MARK: - Detail page

    // #25: the two edit doors open the wizard on their own tab, not on the
    // Name & Icon tab the "+" path starts at.
    func testDetailEditDoorsLandOnTheirOwnWizardTab() {
        let app = launchApp()

        let card = app.buttons["card.cycling"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        tapCardBody(card)
        XCTAssertTrue(app.navigationBars["Cycling"].waitForExistence(timeout: 5))

        app.buttons["detail.editRange"].tap()
        XCTAssertTrue(app.pickers["editor.startHour"].waitForExistence(timeout: 5),
                      "Edit range opens straight onto the Range step")
        XCTAssertFalse(app.textFields["editor.name"].exists, "not the Name & Icon tab")
        app.buttons["editor.cancel"].tap()

        XCTAssertTrue(app.buttons["detail.editMetrics"].waitForExistence(timeout: 5))
        app.buttons["detail.editMetrics"].tap()
        XCTAssertTrue(app.buttons["metric.temp"].waitForExistence(timeout: 5),
                      "Edit metrics opens straight onto the Metrics step")
        XCTAssertFalse(app.pickers["editor.startHour"].exists, "not the Range tab")
        XCTAssertFalse(app.textFields["editor.name"].exists, "not the Name & Icon tab")
        app.buttons["editor.cancel"].tap()
    }

    /// Activity Detail v3 (approved frames `456:358` / `464:2348`, + the
    /// 2026-10-02 day-jump frame `508:417`, + the build-8 hero carousel —
    /// owner rulings 2026-10-31 / 2026-11-01): opens on TODAY — the week-dot
    /// row under the nav, hero (day-score ring + rating word + `−` · Range
    /// pill row · `+`), metric cards averaging the chosen hours, then the
    /// Edit list. The pill row is a native scroll; the whole Range-length
    /// span slides one hour per press, and once it leaves the Range the score
    /// ring becomes the return affordance (no capsule, no Calculate button).
    func testDetailV3ShowsDotRowHeroCarouselMetricCardsAndJumpsDays() {
        let app = launchApp()

        let card = app.buttons["card.cycling"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        tapCardBody(card)
        XCTAssertTrue(app.navigationBars["Cycling"].waitForExistence(timeout: 5))
        // The carousel lives in Explore (lane RETHINK; Report is the default).
        XCTAssertTrue(app.buttons["detail.modeSwitch.explore"].waitForExistence(timeout: 3))
        app.buttons["detail.modeSwitch.explore"].tap()

        // Hero: the DAY score + the day's rating word, and the carousel's
        // span opening ON the Range (Cycling 6–10am = idx 2..<6 today).
        XCTAssertEqual(app.otherElements["detail.score"].label, "Average 86 out of 100, 6 – 10am · Perfect")
        let row = app.descendants(matching: .any)["detail.hourStrip"]
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        XCTAssertEqual(row.label, "Hours 6am to 10am", "the span opens on the Range")
        XCTAssertFalse(app.staticTexts["detail.selectedHour"].exists,
                       "the old big hour label is gone — the hero is ring + word + pill row")
        let back = app.buttons["detail.stepBack"]
        let forward = app.buttons["detail.stepForward"]
        XCTAssertTrue(back.exists)
        XCTAssertTrue(forward.exists)
        XCTAssertFalse(app.buttons["detail.backToRange"].exists,
                       "no back pill while the span sits on the Range")
        XCTAssertFalse(app.staticTexts["detail.rangeLine"].exists,
                       "the shipped Your range line is replaced by the Explore rows")

        // ONE metric card per displayMetric — the grid is not capped at the
        // frames' three. Cycling shows temp/wind/rain/uV.
        XCTAssertTrue(app.otherElements["detail.metric.temp"].exists)
        XCTAssertTrue(app.otherElements["detail.metric.windSpeed"].exists)
        XCTAssertTrue(app.otherElements["detail.metric.rainFall"].exists)
        let uv = app.otherElements["detail.metric.uV"]
        XCTAssertTrue(uv.exists, "a fourth metric gets a fourth card, never truncated away")
        let cards = app.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH 'detail.metric.'"))
        XCTAssertEqual(cards.count, 4, "one card per displayMetric, in order")
        // The mock reads UV 3 on every hour except idx 6 (UV 7): the Range's
        // average is 3.
        XCTAssertTrue(uv.label.hasSuffix("UV 3"), "got \(uv.label)")

        // + slides the WHOLE span one hour (7–11am); the cards re-average live
        // ((3 + 3 + 3 + 7) / 4 = 4); the ring takes the looked-at span's score.
        forward.tap()
        XCTAssertTrue(waitForLabel(row, "Hours 7am to 11am"), "got \(row.label)")
        XCTAssertTrue(waitForLabel(uv, suffix: "UV 4"), "the cards average the chosen hours — got \(uv.label)")
        XCTAssertEqual(app.otherElements["detail.row.yourHours"].label, "Your hours, 6 – 10am, Average 86",
                       "the Range keeps its own row and average")

        // Off the Range the full-width back pill appears; tapping it springs home.
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label == 'Calculate'")).firstMatch.exists,
                       "no Calculate button — the cards are live")
        let returnControl = app.buttons["detail.backToRange"]
        XCTAssertTrue(returnControl.waitForExistence(timeout: 2))
        XCTAssertEqual(returnControl.label, "Back to 6 – 10am")
        XCTAssertFalse(returnControl.frame.intersects(app.otherElements["detail.score"].frame),
                       "the back pill sits under the rows, not on the ring")
        returnControl.tap()
        XCTAssertTrue(waitForLabel(row, "Hours 6am to 10am"), "got \(row.label)")
        XCTAssertTrue(waitForLabel(uv, suffix: "UV 3"), "got \(uv.label)")
        XCTAssertFalse(returnControl.waitForExistence(timeout: 1), "gone once back on the Range")

        // − walks back to the walk start (today's first forecast hour, 4am =
        // idx 0) and dims there: two presses from the 6am Range start.
        XCTAssertTrue(back.isEnabled)
        back.tap()
        XCTAssertTrue(waitForLabel(row, "Hours 5am to 9am"), "got \(row.label)")
        XCTAssertTrue(back.isEnabled)
        back.tap()
        XCTAssertTrue(waitForLabel(row, "Hours 4am to 8am"), "got \(row.label)")
        XCTAssertFalse(back.isEnabled, "− dims when the span starts at the first walkable hour")

        // A horizontal drag scrolls the row natively and the span follows
        // (finger-left = later hours, snapping by pill pitch).
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
            .press(forDuration: 0.1,
                   thenDragTo: row.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)))
        XCTAssertTrue(waitForLabel(row, notEqual: "Hours 4am to 8am"), "the drag moved the span later")
        XCTAssertTrue(back.isEnabled)

        // The Edit doors stay.
        XCTAssertTrue(app.buttons["detail.editRange"].exists)
        XCTAssertEqual(app.buttons["detail.editMetrics"].label, "Edit metrics",
                       "no \u{201C}& thresholds\u{201D}")

        // Week rows and the hour grid are gone.
        let dayRows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'detail.day.'"))
        XCTAssertEqual(dayRows.count, 0, "the week rows were removed (today-only)")
        XCTAssertFalse(app.otherElements["detail.hours.0"].exists, "the hour grid was removed")
        XCTAssertFalse(app.staticTexts["6 – 10am daily"].exists,
                       "the old setup card's range line is gone — the hero owns the hours now")

        // Day-jump (spec 05). Mock fixture: forecast 2026-06-19T00:00Z = 4am
        // Fri in Dubai, 160 hours → day 0 = idx 0..<20, day 1 = 20..<44,
        // day 2 = 44..<68 (Sun 21 Jun). Cycling (6–10am) day 2 Range =
        // idx 50..<54 → the carousel re-opens on it. Mock cycling day 2 is
        // rating-null with score 1; day 0 is Perfect 86.
        XCTAssertTrue(app.descendants(matching: .any)["detail.weekDot"].exists,
                      "the week-dot row sits under the nav")
        let dayTwo = app.buttons["detail.weekDot.2"]
        XCTAssertTrue(dayTwo.exists)
        dayTwo.tap()
        XCTAssertEqual(app.otherElements["detail.score"].label, "Average 1 out of 100, No good time",
                       "the hero re-reads for the jumped day")
        XCTAssertTrue(waitForLabel(row, "Hours 6am to 10am"),
                      "a jump re-opens the span on that day's Range — got \(row.label)")
        XCTAssertFalse(app.buttons["detail.backToRange"].exists)

        app.buttons["detail.weekDot.0"].tap()
        XCTAssertEqual(app.otherElements["detail.score"].label, "Average 86 out of 100, 6 – 10am · Perfect",
                       "back to today")
        XCTAssertTrue(waitForLabel(row, "Hours 6am to 10am"), "got \(row.label)")
    }

    /// Explore off the Range (Figma v2 frame 4): a Looking at row joins,
    /// highlighted, with the SERVER's score for the shown hours (the mock
    /// answers a non-seed window as Good `60 + startHour`: 7 – 11am → 67);
    /// the ring takes that score; "Back to 6 – 10am" springs home and clears
    /// it. A new span drops the stale score before its own arrives. The mock
    /// answers the 8am – 12pm span with no good time and a low score (18),
    /// which the row and ring must still show.
    func testExploreLooksAtOtherHoursAndBacksHome() {
        let app = launchApp()
        let card = app.buttons["card.cycling"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        tapCardBody(card)
        XCTAssertTrue(app.buttons["detail.modeSwitch.explore"].waitForExistence(timeout: 5))
        app.buttons["detail.modeSwitch.explore"].tap()

        let score = app.otherElements["detail.score"]
        let row = app.descendants(matching: .any)["detail.hourStrip"]
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        XCTAssertEqual(row.label, "Hours 6am to 10am", "the full Range is on the row")
        XCTAssertEqual(score.label, "Average 86 out of 100, 6 – 10am · Perfect")
        XCTAssertFalse(app.buttons["detail.backToRange"].exists, "no back pill on the Range")

        app.buttons["detail.stepForward"].tap()
        XCTAssertTrue(waitForLabel(row, "Hours 7am to 11am"), "got \(row.label)")
        let lookingAt = app.otherElements["detail.row.lookingAt"]
        XCTAssertTrue(lookingAt.waitForExistence(timeout: 3))
        XCTAssertTrue(waitForLabel(lookingAt, "Looking at, 7 – 11am, Average 67"), "got \(lookingAt.label)")
        XCTAssertTrue(lookingAt.isSelected, "the looked-at row takes the highlight")
        XCTAssertFalse(app.otherElements["detail.row.yourHours"].isSelected)
        XCTAssertEqual(app.otherElements["detail.row.yourHours"].label, "Your hours, 6 – 10am, Average 86",
                       "the Range keeps its own average")
        XCTAssertTrue(waitForLabel(score, "Average 67 out of 100, for 7 – 11am"), "got \(score.label)")
        let back = app.buttons["detail.backToRange"]
        XCTAssertTrue(back.waitForExistence(timeout: 2))
        XCTAssertEqual(back.label, "Back to 6 – 10am")
        Thread.sleep(forTimeInterval: 0.6)
        attachScreenshot(app, named: "explore-looking-at")

        app.buttons["detail.stepForward"].tap()
        XCTAssertTrue(waitForLabel(row, "Hours 8am to 12pm"), "got \(row.label)")
        XCTAssertTrue(waitForLabel(lookingAt, "Looking at, 8am – 12pm, Average 18"), "got \(lookingAt.label)")
        XCTAssertTrue(waitForLabel(score, "Average 18 out of 100, for 8am – 12pm"), "got \(score.label)")

        back.tap()
        XCTAssertTrue(waitForLabel(row, "Hours 6am to 10am"), "got \(row.label)")
        XCTAssertTrue(lookingAt.waitForNonExistence(timeout: 2), "Looking at goes on return")
        XCTAssertTrue(waitForLabel(score, "Average 86 out of 100, 6 – 10am · Perfect"), "got \(score.label)")
        XCTAssertTrue(back.waitForNonExistence(timeout: 2))
    }

    /// After today's hours (owner rulings 05 a / 06 a, Figma v2 frames 5,
    /// 3, 3b, 7): pinned to 11:20am Dubai, past Cycling's 6 – 10am, the
    /// card shows TOMORROW under a glass overlay; a tap dismisses it. The
    /// detail opens on tomorrow with the hours-over row on top and the
    /// Coming days list; tapping the row slides it away; today stays
    /// reachable from its greyed dot, with no row there.
    func testPassedHoursMoveTheCardToTomorrowUnderTheOverlayAndRow() {
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE", "UITEST_LOCATION",
                                        "UITEST_NOW=2026-06-19T07:20:00Z"])
        let card = app.buttons["card.cycling"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["ringCaption.cycling"].label, "Tomorrow")
        XCTAssertEqual(app.staticTexts["ringCaption.fishing-lite"].label, "Average",
                       "3 – 7pm is still ahead: Fishing Lite stays on today")
        let overlay = app.buttons["card.overlay.cycling"]
        XCTAssertTrue(overlay.exists)
        XCTAssertEqual(overlay.label,
                       "Your chosen hours of 6 – 10am have passed, you are seeing tomorrow\u{2019}s score.")
        XCTAssertFalse(app.buttons["card.overlay.fishing-lite"].exists, "the overlay covers that card only")
        attachScreenshot(app, named: "passed-card-overlay")

        overlay.tap()
        XCTAssertTrue(overlay.waitForNonExistence(timeout: 2), "a tap dismisses the overlay")
        XCTAssertTrue(card.exists, "and the card stays — on tomorrow")
        XCTAssertEqual(app.staticTexts["ringCaption.cycling"].label, "Tomorrow")
        attachScreenshot(app, named: "passed-card-after-tap")

        tapCardBody(card)
        XCTAssertTrue(app.navigationBars["Cycling"].waitForExistence(timeout: 5))
        let row = app.buttons["detail.hoursOver"]
        XCTAssertTrue(row.waitForExistence(timeout: 3), "the detail opens on tomorrow under the hours-over row")
        XCTAssertTrue(row.label.hasPrefix("Today\u{2019}s hours are over"), "got \(row.label)")
        XCTAssertTrue(app.descendants(matching: .any)["detail.comingDays"].exists, "the Coming days list")
        XCTAssertTrue(app.otherElements["detail.score"].label.hasPrefix("Tomorrow"),
                      "the ring is captioned Tomorrow — got \(app.otherElements["detail.score"].label)")
        attachScreenshot(app, named: "passed-detail-row")

        row.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 3), "the row slides away")
        attachScreenshot(app, named: "passed-detail-after-tap")

        let today = app.buttons["detail.weekDot.0"]
        XCTAssertTrue(today.exists, "today stays reachable from its greyed dot")
        today.tap()
        XCTAssertTrue(waitForLabel(app.otherElements["detail.score"], "Average 86 out of 100, 6 – 10am · Perfect"),
                      "today's own result")
        XCTAssertFalse(app.buttons["detail.hoursOver"].exists, "no row on today")
        XCTAssertFalse(app.descendants(matching: .any)["detail.comingDays"].exists)
    }

    /// Item 2: pulling the dashboard list down refreshes it in place — the
    /// mock is fetched exactly once more (read off the DEBUG-only
    /// `uitest.fetchCount` probe) and the cards stay rendered through and
    /// after the pull. Launch fetches once: the location fix's reload and
    /// the foreground return are served from the 3 h forecast cache (lane
    /// CACHE — they fetched a second time before it), while the pull always
    /// bypasses it.
    func testDashboardPullToRefreshKeepsTheListRendered() {
        let app = launchApp()
        let card = app.buttons["card.cycling"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        let fetchCount = app.descendants(matching: .any)["uitest.fetchCount"]
        XCTAssertTrue(fetchCount.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForSwitchValue(fetchCount, "1"), "launch fetches once, got \(String(describing: fetchCount.value))")
        XCTAssertTrue(waitForSwitchValue(probe("uitest.lastCoordinates", in: app), Self.gpsFixCoordinates),
                      "the GPS fix is what is rated")
        // Nothing else fetches while the dashboard rests.
        XCTAssertTrue(valueStays(fetchCount, "1", for: 1), "the count has settled before the pull")
        let start = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        start.press(forDuration: 0.05,
                    thenDragTo: start.withOffset(CGVector(dx: 0, dy: 320)))
        XCTAssertTrue(waitForSwitchValue(fetchCount, "2"),
                      "the pull refetches, got \(String(describing: fetchCount.value))")
        XCTAssertTrue(card.waitForExistence(timeout: 5), "the list is still rendered after the pull")
        XCTAssertTrue(app.buttons["card.fishing-lite"].exists)
        XCTAssertFalse(app.staticTexts["Checking conditions…"].exists,
                       "a pull never swaps the list for the full-screen spinner")
        tapCardBody(card)
        XCTAssertTrue(app.navigationBars["Cycling"].waitForExistence(timeout: 5),
                      "the refreshed list is live")
    }

    /// The fix arrives after launch, then a refinement a few metres away
    /// (UITEST_LOCATION_LATE): the launch still rates exactly once, with
    /// the fix.
    func testALateLocationFixStillRatesTheLaunchOnce() {
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE",
                                        "UITEST_LOCATION", "UITEST_LOCATION_LATE"])
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 8))
        let fetchCount = probe("uitest.fetchCount", in: app)
        XCTAssertTrue(waitForSwitchValue(fetchCount, "1"), "the fix rates the launch, got \(String(describing: fetchCount.value))")
        XCTAssertTrue(waitForSwitchValue(probe("uitest.lastCoordinates", in: app), Self.gpsFixCoordinates))
        // The refined fix lands about a second after the first.
        XCTAssertTrue(valueStays(fetchCount, "1", for: 3),
                      "a refinement is not a move, got \(String(describing: fetchCount.value))")
    }

    /// Lane CACHE, owner rule 4: the dashboard still says how old its
    /// forecast is, now in the open Refresh button's VoiceOver value (the
    /// visible "Updated" text is gone) — the fetch instant on the device
    /// clock (the mock pins the clock to 00:30Z and the device zone to
    /// Dubai, +4 → 4:30).
    func testRefreshButtonCarriesTheForecastAgeInItsValue() {
        let app = launchApp()
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["forecastUpdated"].exists, "the visible Updated text is gone")
        app.buttons["floatingPlus"].tap()
        let refresh = app.buttons["floatingPlus.refresh"]
        XCTAssertTrue(refresh.waitForExistence(timeout: 5))
        XCTAssertEqual(refresh.label, "Refresh forecast")
        XCTAssertEqual(refresh.value as? String, "Updated 4:30")
    }

    /// Build 8 fade slice: the band melt is a backdrop under the list — the
    /// first card is hittable inside the melt zone (its top edge), the
    /// header still renders over the band, and a screenshot of the resting
    /// dashboard is kept for review.
    func testBandMeltNeverInterceptsTheFirstCard() {
        let app = launchApp()
        let card = app.buttons["card.cycling"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["headerTime"].exists)
        XCTAssertTrue(card.isHittable, "the melt must not cover the first card")
        attachScreenshot(app, named: "dashboard-band-melt")
        // A tap near the card's top edge — inside the melt's strongest band.
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.1)).tap()
        XCTAssertTrue(app.navigationBars["Cycling"].waitForExistence(timeout: 5),
                      "the tap reached the card, not the backdrop")
    }

    /// Build 8 dark mode: `UITEST_APPEARANCE=dark` pins the scheme (the app
    /// itself follows the system). Walks dashboard → detail → one + (the
    /// Score capsule shows) → back, keeping a screenshot of each for the
    /// owner's by-eye check against the approved dark frames — no
    /// accessibility surface exposes a colour.
    func testDarkAppearanceWalksDashboardAndDetail() {
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE", "UITEST_LOCATION",
                                        "UITEST_APPEARANCE=dark"])
        let card = app.buttons["card.cycling"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        assertAppearance(app, "dark")
        XCTAssertTrue(app.staticTexts["headerTime"].exists)
        XCTAssertTrue(app.buttons["card.fishing-lite"].exists)
        assertHeaderNumeralSwap(app)
        attachScreenshot(app, named: "header-dark")
        attachScreenshot(app, named: "dashboard-dark")

        tapCardBody(card)
        XCTAssertTrue(app.navigationBars["Cycling"].waitForExistence(timeout: 5))
        let row = app.descendants(matching: .any)["detail.hourStrip"]
        XCTAssertTrue(app.staticTexts["detail.yourHours"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.otherElements["detail.score"].exists)
        XCTAssertTrue(app.otherElements["detail.metric.temp"].exists)
        Thread.sleep(forTimeInterval: 0.6)
        attachScreenshot(app, named: "detail-dark")

        app.buttons["detail.modeSwitch.explore"].tap()
        XCTAssertTrue(app.buttons["detail.stepForward"].waitForExistence(timeout: 3))
        app.buttons["detail.stepForward"].tap()
        XCTAssertTrue(waitForLabel(row, "Hours 7am to 11am"), "got \(row.label)")
        XCTAssertTrue(app.otherElements["detail.row.lookingAt"].waitForExistence(timeout: 3))
        Thread.sleep(forTimeInterval: 0.6)
        attachScreenshot(app, named: "detail-dark-span")

        app.navigationBars["Cycling"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5), "back returns to the dashboard")
    }

    // MARK: - Dynamic Type (owner rulings 8 / 9a / 5, build 8)

    /// The largest size the pass is walked at: the hero stacks (ring on top,
    /// the hour row block under it), the grid is one column, and nothing on
    /// the dashboard or the detail runs past the screen's edges. The full
    /// walk — + → Score → return → back — must still work.
    func testAccessibilityXXLStacksTheHeroAndNothingOverflows() {
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE", "UITEST_LOCATION",
                                        "UITEST_APPEARANCE=light"],
                            contentSize: .accessibilityExtraExtraLarge)
        let card = app.buttons["card.cycling"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertTrue(card.isHittable)
        // The header's words stop at xxxLarge (note 36, POLISH item 6): the
        // 11pt location label grows past its default ~13pt line but never
        // to an accessibility size. The text size reaching the app is
        // checked on the detail's range line below.
        let location = app.buttons["headerLocation"]
        XCTAssertTrue(location.exists)
        XCTAssertGreaterThan(location.frame.height, 16, "the header still scales up to its cap")
        XCTAssertLessThan(location.frame.height, 30, "the header stops at xxxLarge")
        XCTAssertTrue(app.staticTexts["headerTime"].exists)
        XCTAssertTrue(app.buttons["settingsGear"].isHittable)
        assertNothingOverflowsHorizontally(app)
        attachScreenshot(app, named: "dashboard-ax-xxl")

        tapCardBody(card)
        XCTAssertTrue(app.navigationBars["Cycling"].waitForExistence(timeout: 5))
        let score = app.otherElements["detail.score"]
        let row = app.descendants(matching: .any)["detail.hourStrip"]
        let line = app.staticTexts["detail.yourHours"]
        XCTAssertTrue(line.waitForExistence(timeout: 3))
        // The launch argument took effect: the 13pt Your hours line is far
        // taller than its default ~16pt line.
        XCTAssertGreaterThan(line.frame.height, 30, "the text size reached the app")
        XCTAssertTrue(line.isHittable)
        Thread.sleep(forTimeInterval: 0.6)
        assertNothingOverflowsHorizontally(app)
        attachScreenshot(app, named: "detail-report-ax-xxl")
        let explore = app.buttons["detail.modeSwitch.explore"]
        XCTAssertTrue(explore.isHittable, "the switch stays reachable at AX sizes")
        explore.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        XCTAssertTrue(score.exists)
        XCTAssertTrue(row.isHittable)
        XCTAssertTrue(app.buttons["detail.stepForward"].isHittable)
        // Ruling 5: the hour row drops UNDER the ring column.
        XCTAssertGreaterThanOrEqual(row.frame.minY, score.frame.maxY - 0.5,
                                    "the hero stacks: the row block sits under the ring")
        let tempCard = app.otherElements["detail.metric.temp"]
        XCTAssertTrue(tempCard.exists)
        // One column: the card is its content's height, not a full-width
        // square with an empty gap above the gauge.
        XCTAssertLessThan(tempCard.frame.height, tempCard.frame.width * 0.9,
                          "single-column metric card is intrinsic: \(tempCard.frame)")
        Thread.sleep(forTimeInterval: 0.6)
        assertNothingOverflowsHorizontally(app)
        attachScreenshot(app, named: "detail-ax-xxl")

        app.buttons["detail.stepForward"].tap()
        XCTAssertTrue(waitForLabel(row, "Hours 7am to 11am"), "got \(row.label)")
        let lookingAt = app.otherElements["detail.row.lookingAt"]
        XCTAssertTrue(lookingAt.waitForExistence(timeout: 3))
        XCTAssertTrue(waitForLabel(score, "Average 67 out of 100, for 7 – 11am"), "got \(score.label)")
        Thread.sleep(forTimeInterval: 0.6)
        assertNothingOverflowsHorizontally(app)

        let returnControl = app.buttons["detail.backToRange"]
        scrollTo(returnControl, in: app)
        XCTAssertTrue(returnControl.isHittable)
        returnControl.tap()
        XCTAssertTrue(waitForLabel(row, "Hours 6am to 10am"), "got \(row.label)")
        XCTAssertTrue(lookingAt.waitForNonExistence(timeout: 2))

        // The edit circles keep 44pt and stay reachable below the grid.
        let editRange = app.buttons["detail.editRange"]
        scrollTo(editRange, in: app)
        XCTAssertTrue(editRange.isHittable)
        XCTAssertTrue(app.buttons["detail.editMetrics"].isHittable)
        assertNothingOverflowsHorizontally(app)

        app.navigationBars["Cycling"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5), "back returns to the dashboard")
    }

    /// AX5 (lane RETHINK, done-when): the passed-day overlay, the hours-over
    /// row, Coming days and the Explore rows never run off the screen;
    /// screenshots of each for the by-eye clip check.
    func testPassedDaySurfacesHoldAtAccessibilityXXXL() {
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE", "UITEST_LOCATION",
                                        "UITEST_APPEARANCE=light", "UITEST_NOW=2026-06-19T07:20:00Z"],
                            contentSize: .accessibilityExtraExtraExtraLarge)
        let card = app.buttons["card.cycling"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        let overlay = app.buttons["card.overlay.cycling"]
        scrollTo(overlay, in: app)
        XCTAssertTrue(overlay.isHittable)
        XCTAssertLessThanOrEqual(overlay.frame.height, card.frame.height + 0.5, "the overlay covers that card only")
        assertNothingOverflowsHorizontally(app)
        attachScreenshot(app, named: "ax5-overlay")
        overlay.tap()
        XCTAssertTrue(overlay.waitForNonExistence(timeout: 2))
        attachScreenshot(app, named: "ax5-card-tomorrow")

        tapCardBody(card)
        let row = app.buttons["detail.hoursOver"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        assertNothingOverflowsHorizontally(app)
        attachScreenshot(app, named: "ax5-hours-over")
        let coming = app.descendants(matching: .any)["detail.comingDays"]
        scrollTo(coming, in: app)
        XCTAssertTrue(coming.exists && coming.isHittable, "the Coming days list is on screen before the check")
        assertNothingOverflowsHorizontally(app)
        attachScreenshot(app, named: "ax5-coming-days")

        app.swipeDown()
        app.swipeDown()
        let explore = app.buttons["detail.modeSwitch.explore"]
        scrollTo(explore, in: app)
        explore.tap()
        let forward = app.buttons["detail.stepForward"]
        XCTAssertTrue(forward.waitForExistence(timeout: 3))
        forward.tap()
        let lookingAt = app.otherElements["detail.row.lookingAt"]
        XCTAssertTrue(lookingAt.waitForExistence(timeout: 3))
        Thread.sleep(forTimeInterval: 0.6)
        assertNothingOverflowsHorizontally(app)
        attachScreenshot(app, named: "ax5-explore-rows")
    }

    /// The smallest size: the hero keeps its side-by-side layout and the
    /// text shrinks from the Figma defaults.
    func testExtraSmallKeepsTheSideBySideHero() {
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE", "UITEST_LOCATION",
                                        "UITEST_APPEARANCE=light"],
                            contentSize: .extraSmall)
        let card = app.buttons["card.cycling"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        tapCardBody(card)
        XCTAssertTrue(app.navigationBars["Cycling"].waitForExistence(timeout: 5))
        let score = app.otherElements["detail.score"]
        let row = app.descendants(matching: .any)["detail.reportStrip"]
        let line = app.staticTexts["detail.yourHours"]
        XCTAssertTrue(line.waitForExistence(timeout: 3))
        // The launch argument took effect: the 13pt footnote line shrinks
        // (12pt at extra small — a line under the default ~15.5pt).
        XCTAssertLessThan(line.frame.height, 15.2, "the text size reached the app")
        XCTAssertLessThan(row.frame.minY, score.frame.maxY, "side by side: the row sits beside the ring")
        XCTAssertGreaterThan(row.frame.minX, score.frame.maxX, "the row is right of the ring column")
        assertNothingOverflowsHorizontally(app)
        Thread.sleep(forTimeInterval: 0.6)
        attachScreenshot(app, named: "detail-xs")
    }

    /// Every on-screen text, button and metric card stays inside the
    /// screen's width (0.5pt tolerance).
    private func assertNothingOverflowsHorizontally(_ app: XCUIApplication,
                                                    file: StaticString = #filePath, line: UInt = #line) {
        let width = app.windows.firstMatch.frame.width
        let queries: [XCUIElementQuery] = [
            app.staticTexts,
            app.buttons,
            app.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH 'detail.'")),
        ]
        for query in queries {
            for element in query.allElementsBoundByIndex where element.exists {
                let frame = element.frame
                guard !frame.isEmpty else { continue }
                XCTAssertGreaterThanOrEqual(frame.minX, -0.5,
                                            "\(element.identifier) '\(element.label)' runs off the left edge: \(frame)",
                                            file: file, line: line)
                XCTAssertLessThanOrEqual(frame.maxX, width + 0.5,
                                         "\(element.identifier) '\(element.label)' runs off the right edge: \(frame)",
                                         file: file, line: line)
            }
        }
    }

    /// Keeps one element's screenshot in the test result, for a by-eye
    /// before/after comparison.
    private func attachElementScreenshot(_ screenshot: XCUIScreenshot, named name: String) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func attachScreenshot(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Polls an element's accessibility label — the row's span follows a
    /// native scroll, so a read straight after a tap can race the settle.
    private func waitForLabel(_ element: XCUIElement,
                              _ label: String? = nil,
                              suffix: String? = nil,
                              notEqual: String? = nil,
                              timeout: TimeInterval = 3) -> Bool {
        let predicate: NSPredicate
        if let label {
            predicate = NSPredicate(format: "label == %@", label)
        } else if let suffix {
            predicate = NSPredicate(format: "label ENDSWITH %@", suffix)
        } else {
            predicate = NSPredicate(format: "label != %@", notEqual ?? "")
        }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    // MARK: - Push opt-in client

    /// A UI-test probe (see the header): read its `value` with the dashboard
    /// on screen.
    private func probe(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    /// The mock geocoder's first result for any query, and the UITEST_LOCATION
    /// fix, as the coordinate probe writes them.
    private static let pickedCityCoordinates = "25.08,55.14"
    private static let gpsFixCoordinates = "25.20,55.27"

    /// True when `element`'s value is still `value` after `seconds` — for a
    /// change that must NOT happen (a late refetch, say).
    private func valueStays(_ element: XCUIElement, _ value: String, for seconds: TimeInterval) -> Bool {
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", value), object: element)
        return XCTWaiter().wait(for: [changed], timeout: seconds) == .timedOut
    }

    /// The brightness (0 black … 1 white) of the page background: a pixel
    /// in the left gutter, below the header band, where no card reaches.
    private func backgroundBrightness(of app: XCUIApplication) -> Double {
        let image = app.screenshot().image
        guard let cgImage = image.cgImage else { return -1 }
        let x = Int(4 * image.scale)
        let y = Int(Double(cgImage.height) * 0.85)
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return -1 }
        context.draw(cgImage, in: CGRect(x: -x, y: -(cgImage.height - 1 - y), width: cgImage.width, height: cgImage.height))
        return (0.299 * Double(pixel[0]) + 0.587 * Double(pixel[1]) + 0.114 * Double(pixel[2])) / 255
    }

    /// The pinned appearance really drew: a dark page in dark, a light one in light.
    private func assertAppearance(_ app: XCUIApplication, _ appearance: String,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let brightness = backgroundBrightness(of: app)
        if appearance == "dark" {
            XCTAssertLessThan(brightness, 0.3, "a dark page, got brightness \(brightness)", file: file, line: line)
        } else {
            XCTAssertGreaterThan(brightness, 0.7, "a light page, got brightness \(brightness)", file: file, line: line)
        }
    }

    /// Drags the open sheet down from its title bar to the bottom of the
    /// screen — the swipe-to-dismiss gesture.
    private func dragSheetDown(in app: XCUIApplication) {
        let start = app.navigationBars.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        start.press(forDuration: 0.05,
                    thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)),
                    withVelocity: .fast, thenHoldForDuration: 0)
    }

    /// The share of an element's pixels that read as the system red (the
    /// destructive role's colour) — text in red, not in the default tint.
    private func redPixelShare(of element: XCUIElement) -> Double {
        let image = element.screenshot().image
        guard let cgImage = image.cgImage else { return 0 }
        let width = cgImage.width, height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        var redPixels = 0
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            let red = Int(pixels[offset]), green = Int(pixels[offset + 1]), blue = Int(pixels[offset + 2])
            if red > 180 && green < 110 && blue < 110 { redPixels += 1 }
        }
        return Double(redPixels) / Double(width * height)
    }

    /// Polls an XCUI switch for a target value — the enable flow completes
    /// asynchronously (permission → registration), so a plain read races it.
    private func waitForSwitchValue(_ element: XCUIElement, _ value: String,
                                    timeout: TimeInterval = 5) -> Bool {
        let predicate = NSPredicate(format: "value == %@", value)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    private func tapToggle(_ toggle: XCUIElement) {
        // The identifier sits on the whole Toggle row — tap the nested switch.
        let control = toggle.switches.firstMatch
        (control.exists ? control : toggle).tap()
    }

    /// Note 27 regression guard: a plain TAP on the switch — not a slide of
    /// the knob, not XCUI's element tap — runs the opt-in. Coordinate taps on
    /// the track (left half) and the knob (right half) both land it ON. This
    /// passed before any change (the tester's taps were simulator mouse
    /// clicks); the hardware check stays owed.
    func testNotificationsSwitchFlipsOnAPlainTapOnTrackOrKnob() {
        for dx in [0.3, 0.75] {
            let app = launchApp()
            XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))
            app.buttons["settingsGear"].tap()
            app.openSettingsRow("settings.row.notifications")
            let row = app.switches["settings.notifications"]
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            let knob = row.switches.firstMatch.exists ? row.switches.firstMatch : row
            knob.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.5)).tap()
            XCTAssertTrue(waitForSwitchValue(row, "1"), "a tap at \(dx) of the switch turns it on")
            app.terminate()
        }
    }

    func testNotificationsToggleEnablesWhenPromptGranted() {
        let app = launchApp()

        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))
        app.buttons["settingsGear"].tap()
        app.openSettingsRow("settings.row.notifications")
        let toggle = app.switches["settings.notifications"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "the NOTIFICATIONS row exists")
        XCTAssertEqual(toggle.value as? String, "0", "off until the user opts in — no inert switches")

        tapToggle(toggle)

        // The mock authorizer grants — the toggle lands ON only when the
        // permission flow actually completes.
        XCTAssertTrue(waitForSwitchValue(toggle, "1"), "granted prompt → enabled")
    }

    func testNotificationsToggleStaysOffWhenPromptDenied() {
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE",
                                        "UITEST_LOCATION", "UITEST_PUSH_DENY"])

        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))
        app.buttons["settingsGear"].tap()
        app.openSettingsRow("settings.row.notifications")
        let toggle = app.switches["settings.notifications"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))

        tapToggle(toggle)

        XCTAssertFalse(waitForSwitchValue(toggle, "1", timeout: 2),
                       "denied prompt → the switch reverts; it never lies ON")
        XCTAssertEqual(toggle.value as? String, "0", "the switch reads off")
        app.leaveSettingsPage()
        app.buttons["Done"].tap()
        XCTAssertTrue(waitForSwitchValue(probe("uitest.pushPrompts", in: app), "1"),
                      "the tap really asked for permission")
    }

    func testNotificationsToggleRoutesThroughCityPickerWithoutALocation() {
        // GPS denied, no home: routes the opt-in through onboarding — here
        // the city-picker door. Cancelling abandons it.
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE",
                                        "UITEST_LOCATION_DENIED"])

        XCTAssertTrue(app.buttons["settingsGear"].waitForExistence(timeout: 5))
        app.buttons["settingsGear"].tap()
        app.openSettingsRow("settings.row.notifications")
        let toggle = app.switches["settings.notifications"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))

        tapToggle(toggle)

        XCTAssertTrue(app.textFields["cityPicker.search"].waitForExistence(timeout: 5),
                      "no real location → the city picker opens before any permission prompt")
        app.buttons["cityPicker.cancel"].tap()
        XCTAssertFalse(waitForSwitchValue(toggle, "1", timeout: 2),
                       "dismissing the picker without a home abandons the opt-in")
        XCTAssertEqual(toggle.value as? String, "0", "the switch reads off")
        app.leaveSettingsPage()
        app.buttons["Done"].tap()
        XCTAssertTrue(valueStays(probe("uitest.pushPrompts", in: app), "0", for: 1.5),
                      "no permission prompt without a location")
    }

    func testTheBellInTheOpenFloatingPlusOpensSettingsAndClosesTheButton() {
        let app = launchApp()

        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["floatingPlus.bell"].exists, "closed: no bell")
        app.buttons["floatingPlus"].tap()
        let bell = app.buttons["floatingPlus.bell"]
        XCTAssertTrue(bell.waitForExistence(timeout: 3), "notifications are off: the bell is in the open button")
        XCTAssertEqual(bell.label, "Turn on notifications")
        XCTAssertFalse(app.buttons["pushCallout"].exists, "the prompt card is gone")
        bell.tap()

        // The bell opens Settings at its root; the switch sits one page
        // down, behind the Notifications row.
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5),
                      "the bell opens the Settings sheet at its root")
        app.openSettingsRow("settings.row.notifications")
        XCTAssertTrue(app.switches["settings.notifications"].waitForExistence(timeout: 5),
                      "the Notifications row reaches the switch")
        app.leaveSettingsPage()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["floatingPlus"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["floatingPlus.refresh"].exists, "the button closed when Settings opened")
    }

    // MARK: - Lane B screen tour (evidence shots for the owner page)

    func testLaneBScreenTourLight() { laneBScreenTour(appearance: "light") }
    func testLaneBScreenTourDark() { laneBScreenTour(appearance: "dark") }

    /// Walks the Lane B states that need taps and attaches a screenshot of
    /// each: the closed and the open floating "+",
    /// Settings with the compact Appearance segment, then both feedback
    /// sheets opened from their Settings rows.
    private func laneBScreenTour(appearance: String) {
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE",
                                        "UITEST_LOCATION",
                                        "UITEST_NOW=2026-06-19T05:00:00Z",
                                        "UITEST_APPEARANCE=\(appearance)"])
        XCTAssertTrue(app.buttons["floatingPlus"].waitForExistence(timeout: 5))
        assertAppearance(app, appearance)
        attachScreenshot(app, named: "laneB-\(appearance)-1-closed")

        app.buttons["floatingPlus"].tap()
        XCTAssertTrue(app.buttons["floatingPlus.bell"].waitForExistence(timeout: 2))
        sleep(1)
        attachScreenshot(app, named: "laneB-\(appearance)-2-open-notifications-off")
        // A tap outside the three buttons closes it and does nothing else.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        XCTAssertTrue(app.buttons["floatingPlus.bell"].waitForNonExistence(timeout: 3))

        app.buttons["settingsGear"].tap()
        XCTAssertTrue(app.segmentedControls["settings.appearance"].waitForExistence(timeout: 5))
        sleep(1)
        attachScreenshot(app, named: "laneB-\(appearance)-4-settings")
        app.openSettingsRow("settings.row.feedback")
        for (row, shot) in [("settings.feedback.suggestion", "5-suggestion-sheet"),
                            ("settings.feedback.liked", "6-liked-sheet")] {
            let button = scrollToSettingsRow(row, in: app)
            button.tap()
            XCTAssertTrue(app.textViews["feedback.editor"].waitForExistence(timeout: 5))
            sleep(1)
            attachScreenshot(app, named: "laneB-\(appearance)-\(shot)")
            app.buttons["feedback.cancel"].tap()
            XCTAssertTrue(app.textViews["feedback.editor"].waitForNonExistence(timeout: 3))
        }
    }

    // MARK: - Location screen tour (Part D)

    func testLocationScreenTourLight() { locationScreenTour(appearance: "light") }
    func testLocationScreenTourDark() { locationScreenTour(appearance: "dark") }

    /// Every state of the Location screen, its city search, the main
    /// screen's top line and the Settings Home row, one screenshot each,
    /// named "location-<appearance>-<number>-<state>". Each launch sets up
    /// the states its arguments allow.
    private func locationScreenTour(appearance: String) {
        let base = ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE",
                    "UITEST_APPEARANCE=\(appearance)"]
        func shot(_ app: XCUIApplication, _ name: String) {
            sleep(1)
            attachScreenshot(app, named: "location-\(appearance)-\(name)")
        }

        // Launch 1: location allowed, the town found is "Dubai".
        var app = launchApp(arguments: base + ["UITEST_LOCATION", "UITEST_TOWN=Dubai"])
        XCTAssertTrue(waitForHeaderName("DUBAI", in: app), "the town names the top line")
        assertAppearance(app, appearance)
        let oneLineHeight = headerLocationLine(in: app).frame.height
        shot(app, "01-main-short-name")
        headerLocationLine(in: app).tap()
        XCTAssertTrue(waitForLocationStatus("Location: Dubai", in: app))
        shot(app, "02-location-current-town")
        openCitySearchFromLocationScreen(in: app)
        shot(app, "03-search-no-query")
        pickCity("Paris", in: app)
        XCTAssertTrue(waitForLocationStatus("Home: Paris", in: app))
        shot(app, "04-location-home-set")
        openCitySearchFromLocationScreen(in: app)
        app.textFields["cityPicker.search"].typeText("Abu Dhabi")
        XCTAssertTrue(app.buttons["cityPicker.result.0"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["cityPicker.useCurrent"].label.contains("Replaces Paris"))
        shot(app, "05-search-results-replaces")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(waitForLocationStatus("Home: Paris", in: app))
        app.buttons["location.close"].tap()
        XCTAssertTrue(waitForHeaderName("PARIS", in: app))

        // The top line's other heights: a name on two lines, then a cut one.
        let twoLineName = "Jumeirah Lake Towers Cluster Residences"
        setHomeThroughSettings(twoLineName, in: app)
        closeLocationScreen(in: app)
        shot(app, "06-settings-home-picked-city")
        app.buttons["Done"].tap()
        XCTAssertTrue(waitForHeaderName(twoLineName.uppercased(), in: app))
        let twoLineHeight = headerLocationLine(in: app).frame.height
        XCTAssertGreaterThan(twoLineHeight, oneLineHeight + 5, "the name takes two lines")
        shot(app, "07-main-two-line-name")

        let cutName = "Mohammed Bin Rashid Al Maktoum City District One Crystal Lagoon Villas East Gate"
        setHomeThroughSettings(cutName, in: app)
        closeLocationScreen(in: app)
        app.buttons["Done"].tap()
        XCTAssertTrue(waitForHeaderName(cutName.uppercased(), in: app))
        let cutHeight = headerLocationLine(in: app).frame.height
        shot(app, "08-main-cut-name")
        headerLocationLine(in: app).tap()
        XCTAssertFalse(app.navigationBars["Location"].waitForExistence(timeout: 1),
                       "the first tap on a cut name shows it in full instead of opening the screen")
        XCTAssertGreaterThan(headerLocationLine(in: app).frame.height, cutHeight + 5, "the full name is taller")
        attachScreenshot(app, named: "location-\(appearance)-09-main-cut-name-shown-in-full")
        app.terminate()

        // Launch 2: allowed, but the town lookup never ends.
        app = launchApp(arguments: base + ["UITEST_LOCATION", "UITEST_TOWN_LOOKUP_HANGS"])
        openLocationScreenFromSettings(in: app)
        XCTAssertTrue(waitForLocationStatus("Location: Finding…", in: app))
        shot(app, "10-location-finding")
        app.terminate()

        // Launch 3: permission not asked yet.
        app = launchApp(arguments: base)
        openLocationScreenFromSettings(in: app)
        XCTAssertTrue(waitForLocationStatus("Location: Not set", in: app))
        shot(app, "11-location-not-asked")
        app.terminate()

        // Launch 4: denied.
        app = launchApp(arguments: base + ["UITEST_LOCATION_DENIED"])
        XCTAssertTrue(app.buttons["settingsGear"].waitForExistence(timeout: 5))
        app.buttons["settingsGear"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        shot(app, "12-settings-home-location-off")
        app.openSettingsRow("settings.row.home")
        XCTAssertTrue(waitForLocationStatus("Location: Off", in: app))
        shot(app, "13-location-denied")
        openCitySearchFromLocationScreen(in: app)
        XCTAssertTrue(app.buttons["cityPicker.useCurrent"].label.contains("Open Settings"))
        shot(app, "14-search-denied")
        app.terminate()

        // Launch 5: restricted.
        app = launchApp(arguments: base + ["UITEST_LOCATION_RESTRICTED"])
        openLocationScreenFromSettings(in: app)
        XCTAssertTrue(waitForLocationStatus("Location: Restricted", in: app))
        shot(app, "15-location-restricted")
        app.terminate()

        // Launches 6 and 7: a search that finds nothing, and one that fails.
        for (geocodeArgument, expectedMessage, name) in [
            ("UITEST_GEOCODE=empty", "No places found — try a different search.", "16-search-no-places"),
            ("UITEST_GEOCODE=fail", "Search failed — check your connection and try again.", "17-search-failed"),
        ] {
            app = launchApp(arguments: base + ["UITEST_LOCATION", geocodeArgument])
            openLocationScreenFromSettings(in: app)
            openCitySearchFromLocationScreen(in: app)
            let search = app.textFields["cityPicker.search"]
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            search.typeText("Atlantis")
            let message = app.descendants(matching: .any)["cityPicker.message"]
            XCTAssertTrue(message.waitForExistence(timeout: 5))
            XCTAssertEqual(message.label, expectedMessage)
            shot(app, name)
            app.terminate()
        }
    }

    // MARK: - Lane POLISH screen tour (build 10, mini-edits lane)

    /// Note 36 / POLISH item 6: at AX-XXXL the header (location, numeral,
    /// meta line) stays inside the top 40% of the screen and the first card
    /// still renders.
    func testHeaderStaysInTheTopFortyPercentAtAccessibilityXXXL() {
        let app = launchApp(contentSize: .accessibilityExtraExtraExtraLarge)
        let card = app.buttons["card.cycling"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        let screen = app.windows.firstMatch.frame.height
        let meta = app.staticTexts["headerTime"]
        XCTAssertTrue(meta.exists)
        let headerBottom = meta.frame.maxY
        XCTAssertLessThanOrEqual(headerBottom, screen * 0.4,
                                 "header ends at \(headerBottom) of \(screen)")
    }

    /// Note 36, card half: at AX-XXXL the card strip's hour numerals never
    /// overprint each other ("9 10" read "910").
    func testCardStripNumeralsNeverOverlapAtAccessibilityXXXL() {
        let app = launchApp(contentSize: .accessibilityExtraExtraExtraLarge)
        let card = app.buttons["card.cycling"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        let numerals = card.staticTexts.allElementsBoundByIndex
            .filter { Int($0.label) != nil && $0.frame.width > 0 }
            .sorted { $0.frame.minX < $1.frame.minX }
        XCTAssertGreaterThanOrEqual(numerals.count, 2, "the strip prints its end numerals")
        for (left, right) in zip(numerals, numerals.dropFirst()) {
            XCTAssertLessThanOrEqual(left.frame.maxX, right.frame.minX,
                                     "\(left.label) overlaps \(right.label): \(left.frame) vs \(right.frame)")
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "fixes-item7-card-ax5"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Build-9 addendum new #8: at AX-XXXL the wizard's Next button stays on
    /// screen, tall enough for its own label, and the step's last row scrolls
    /// clear above it instead of showing through it.
    func testWizardNextStaysOnScreenAndClearOfTheListAtAccessibilityXXXL() {
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_LOCATION"],
                            contentSize: .accessibilityExtraExtraExtraLarge)
        let hero = app.buttons["addActivitiesButton"]
        XCTAssertTrue(hero.waitForExistence(timeout: 5))
        hero.tap()
        let next = app.buttons["editor.nextStep"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        let window = app.windows.firstMatch.frame
        XCTAssertTrue(window.contains(next.frame), "Next is wholly on screen: \(next.frame)")
        XCTAssertGreaterThanOrEqual(next.frame.height, 60, "the capsule grows with its AX5 label")

        for _ in 0..<8 { app.swipeUp() }
        let rows = app.staticTexts.allElementsBoundByIndex
            .filter { $0.label != "Next" && $0.frame.height > 0 && $0.frame.minY < window.maxY }
        XCTAssertFalse(rows.isEmpty, "the step's rows are on screen to compare with Next")
        let lowest = rows.map(\.frame.maxY).max() ?? 0
        XCTAssertLessThanOrEqual(lowest, next.frame.minY + 1,
                                 "the last row ends above Next (\(lowest) vs \(next.frame.minY))")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "fixes-item9-wizard-ax5"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testPolishScreenTourLight() { polishScreenTour(appearance: "light") }
    func testPolishScreenTourDark() { polishScreenTour(appearance: "dark") }

    /// The surfaces the owner rules on from screenshots: home at the default
    /// size and at AX-XXXL, the closed floating +, and the detail page
    /// (top and scrolled to its containers).
    private func polishScreenTour(appearance: String) {
        let base = ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE", "UITEST_LOCATION",
                    "UITEST_APPEARANCE=\(appearance)"]
        var app = launchApp(arguments: base)
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))
        assertAppearance(app, appearance)
        sleep(1)
        attachScreenshot(app, named: "polish-\(appearance)-home")

        app.swipeUp()
        XCTAssertTrue(app.buttons["floatingPlus"].waitForExistence(timeout: 5))
        sleep(1)
        attachScreenshot(app, named: "polish-\(appearance)-list-end-closed-plus")
        app.swipeDown()

        tapCardBody(app.buttons["card.cycling"])
        XCTAssertTrue(app.navigationBars["Cycling"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.otherElements["detail.metric.temp"].waitForExistence(timeout: 5))
        sleep(1)
        attachScreenshot(app, named: "polish-\(appearance)-detail")
        app.swipeUp()
        sleep(1)
        attachScreenshot(app, named: "polish-\(appearance)-detail-scrolled")
        app.navigationBars["Cycling"].buttons.firstMatch.tap()

        // A detail with red / amber values on the containers.
        XCTAssertTrue(app.buttons["card.fishing-lite"].waitForExistence(timeout: 5))
        tapCardBody(app.buttons["card.fishing-lite"])
        XCTAssertTrue(app.otherElements["detail.metric.temp"].waitForExistence(timeout: 5))
        sleep(1)
        attachScreenshot(app, named: "polish-\(appearance)-detail-fishing")
        app.navigationBars.buttons.firstMatch.tap()

        // The open floating "+" over the list.
        app.buttons["floatingPlus"].tap()
        XCTAssertTrue(app.buttons["floatingPlus.bell"].waitForExistence(timeout: 3))
        sleep(1)
        attachScreenshot(app, named: "polish-\(appearance)-home-open-plus")
        app.terminate()

        app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_LOCATION",
                                    "UITEST_APPEARANCE=\(appearance)"])
        XCTAssertTrue(app.buttons["addActivitiesButton"].waitForExistence(timeout: 5))
        sleep(1)
        attachScreenshot(app, named: "polish-\(appearance)-first-launch")
        app.terminate()

        app = launchApp(arguments: base, contentSize: .accessibilityExtraExtraExtraLarge)
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))
        sleep(1)
        attachScreenshot(app, named: "polish-\(appearance)-home-ax-xxxl")
        app.terminate()

        app = launchApp(arguments: base, contentSize: .extraExtraExtraLarge)
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))
        sleep(1)
        attachScreenshot(app, named: "polish-\(appearance)-home-xxxl")
    }

    // MARK: - Light / Dark — one value, two controls

    func testHeaderToggleAndSettingsSegmentShareOneAppearance() {
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE",
                                        "UITEST_LOCATION"])

        let toggle = app.buttons["appearanceToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "the toggle mirrors the gear")
        XCTAssertGreaterThanOrEqual(toggle.frame.width, 44, "HIG target")
        let before = toggle.label
        toggle.tap()
        XCTAssertTrue(waitForLabelChange(toggle, from: before, timeout: 2),
                      "the toggle now offers the other appearance")
        let showingDark = toggle.label == "Switch to Light"

        app.buttons["settingsGear"].tap()
        let segment = app.segmentedControls["settings.appearance"]
        XCTAssertTrue(segment.waitForExistence(timeout: 5), "Settings › Appearance")
        XCTAssertTrue(segment.buttons[showingDark ? "Dark" : "Light"].isSelected,
                      "the segment shows the same single value")
        XCTAssertFalse(segment.buttons["System"].exists, "two modes only")

        segment.buttons[showingDark ? "Light" : "Dark"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(waitForLabel(toggle, NSPredicate(format: "label == %@", before), timeout: 3),
                      "and the header follows the segment")
    }

    private func waitForLabelChange(_ element: XCUIElement, from old: String, timeout: TimeInterval) -> Bool {
        waitForLabel(element, NSPredicate(format: "label != %@", old), timeout: timeout)
    }

    private func waitForLabel(_ element: XCUIElement, _ predicate: NSPredicate, timeout: TimeInterval) -> Bool {
        XCTWaiter().wait(for: [expectation(for: predicate, evaluatedWith: element)],
                         timeout: timeout) == .completed
    }

    // MARK: - Feedback and privacy — rows in Settings

    /// Scrolls the open Settings list until the row `identifier` can be
    /// tapped (the lower rows sit below the fold on small phones).
    @discardableResult
    private func scrollToSettingsRow(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        let row = app.buttons[identifier]
        for _ in 0..<6 where !(row.exists && row.isHittable) {
            app.swipeUp()
        }
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Settings offers \(identifier)")
        return row
    }

    /// Opens Settings from the header gear and taps the feedback row
    /// `identifier` (`settings.feedback.suggestion` / `.liked`).
    private func openFeedback(_ app: XCUIApplication, row identifier: String) {
        let gear = app.buttons["settingsGear"]
        XCTAssertTrue(gear.waitForExistence(timeout: 5))
        gear.tap()
        app.openSettingsRow("settings.row.feedback")
        scrollToSettingsRow(identifier, in: app).tap()
    }

    func testSettingsShowsBothFeedbackRowsAndEachOpensItsSheet() {
        let app = launchApp()

        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["feedbackInfo"].exists, "the dashboard has no feedback menu")
        XCTAssertFalse(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS 'Early test build'")).firstMatch.exists,
                       "no test-build line anywhere")

        let testBuildLine = NSPredicate(format: "label CONTAINS 'Early test build'")
        app.buttons["settingsGear"].tap()
        // Form rows are lazy: check the top of Settings now, the lower rows
        // as each comes on screen below.
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts.matching(testBuildLine).firstMatch.exists, "no test-build line atop Settings")
        app.openSettingsRow("settings.row.feedback")
        for (row, title) in [("settings.feedback.suggestion", "Send a suggestion"),
                             ("settings.feedback.liked", "What have you liked?")] {
            let button = scrollToSettingsRow(row, in: app)
            XCTAssertEqual(button.label, title)
            XCTAssertFalse(app.staticTexts.matching(testBuildLine).firstMatch.exists, "no test-build line in Settings")
            button.tap()
            XCTAssertTrue(app.textViews["feedback.editor"].waitForExistence(timeout: 5), "\(title) opens its sheet")
            XCTAssertTrue(app.navigationBars[title].exists, "the sheet is titled \(title)")
            XCTAssertFalse(app.staticTexts.matching(testBuildLine).firstMatch.exists, "no test-build line in \(title)")
            app.buttons["feedback.cancel"].tap()
            XCTAssertTrue(app.textViews["feedback.editor"].waitForNonExistence(timeout: 3))
        }
    }

    func testSettingsShowsThePrivacyPolicyRow() {
        let app = launchApp()
        XCTAssertTrue(app.buttons["settingsGear"].waitForExistence(timeout: 5))
        app.buttons["settingsGear"].tap()

        // Never tapped here: it opens Safari on an outside page.
        let row = scrollToSettingsRow("settings.privacyPolicy", in: app)
        XCTAssertTrue(row.label.contains("Privacy Policy"))
    }

    // MARK: - Weather credit and "Delete my data" — rows in Settings

    func testSettingsShowsTheWeatherCreditAsPlainText() {
        let app = launchApp()
        XCTAssertTrue(app.buttons["settingsGear"].waitForExistence(timeout: 5))
        app.buttons["settingsGear"].tap()
        app.openSettingsRow("settings.row.credits")

        let credit = app.staticTexts["settings.weatherCredit"]
        for _ in 0..<6 where !(credit.exists && credit.isHittable) {
            app.swipeUp()
        }
        XCTAssertTrue(credit.waitForExistence(timeout: 5), "the Credits page carries the weather credit")
        XCTAssertEqual(credit.label, "Weather data by Meteosource")
        XCTAssertFalse(app.buttons["settings.weatherCredit"].exists, "the credit is not a button")
        XCTAssertFalse(app.links["settings.weatherCredit"].exists, "the credit links nowhere")
    }

    /// Opens Settings and scrolls to the "Delete my data" row.
    private func openDeleteMyDataRow(_ app: XCUIApplication) -> XCUIElement {
        let gear = app.buttons["settingsGear"]
        XCTAssertTrue(gear.waitForExistence(timeout: 5))
        gear.tap()
        return scrollToSettingsRow("settings.deleteMyData", in: app)
    }

    private static let deleteConfirmationTitle = "Are you sure you want to delete all your data?"
    private static let deleteSuccessTitle = "Your data has been deleted"

    func testDeleteMyDataAsksFirstAndCancelKeepsEverything() {
        let app = launchApp()
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))

        let row = openDeleteMyDataRow(app)
        XCTAssertEqual(row.label, "Delete my data")
        row.tap()

        let confirmation = app.alerts[Self.deleteConfirmationTitle]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5), "a system alert asks first")
        XCTAssertTrue(confirmation.buttons["Delete"].exists)
        XCTAssertTrue(confirmation.buttons["Cancel"].exists)
        XCTAssertEqual(confirmation.buttons.count, 2, "Delete and Cancel only")
        confirmation.buttons["Cancel"].tap()

        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 3))
        XCTAssertTrue(row.isHittable, "Cancel leaves Settings open")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5), "and the Activities untouched")
        XCTAssertTrue(valueStays(probe("uitest.eraseCalls", in: app), "0", for: 1), "Cancel sends nothing")
    }

    /// While the erase call is in flight (UITEST_ERASE_HANG holds it 30 s)
    /// the sheet is locked: the row and Done are disabled and a swipe does
    /// not close Settings. The row and the confirm button are destructive
    /// (red). Controls: the same swipe closes Settings when no call is held,
    /// and a plain row is not red.
    func testDeleteMyDataLocksTheSheetWhileTheCallIsInFlight() {
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE",
                                        "UITEST_LOCATION", "UITEST_ERASE_HANG"])
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))

        // Control: with nothing in flight, a swipe down closes Settings.
        let gear = app.buttons["settingsGear"]
        gear.tap()
        let doneButton = app.buttons["Done"]
        XCTAssertTrue(doneButton.waitForExistence(timeout: 5))
        dragSheetDown(in: app)
        XCTAssertTrue(doneButton.waitForNonExistence(timeout: 5), "the swipe closes an idle Settings")

        let row = openDeleteMyDataRow(app)
        XCTAssertGreaterThan(redPixelShare(of: row), 0.005, "the row is drawn in the destructive red")
        let privacyRow = scrollToSettingsRow("settings.privacyPolicy", in: app)
        XCTAssertLessThan(redPixelShare(of: privacyRow), 0.001, "control: a plain row has no red")
        scrollToSettingsRow("settings.deleteMyData", in: app).tap()
        let confirmation = app.alerts[Self.deleteConfirmationTitle]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(redPixelShare(of: confirmation.buttons["Delete"]), 0.005,
                             "the confirm button is destructive")
        XCTAssertLessThan(redPixelShare(of: confirmation.buttons["Cancel"]), 0.001, "control: Cancel is not red")
        confirmation.buttons["Delete"].tap()
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 3))

        let disabledRow = NSPredicate(format: "isEnabled == false")
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: disabledRow, object: row)],
                                        timeout: 5), .completed, "the row is disabled while the call runs")
        XCTAssertFalse(doneButton.isEnabled, "Done is disabled while the call runs")
        dragSheetDown(in: app)
        XCTAssertFalse(doneButton.waitForNonExistence(timeout: 3), "the swipe does not close Settings mid-call")
        XCTAssertTrue(row.exists)
        XCTAssertFalse(row.isEnabled, "still in flight")
    }

    func testDeleteMyDataLandsOnTheEmptyFirstScreenAndStaysEmpty() {
        let app = launchApp()
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))

        openDeleteMyDataRow(app).tap()
        let confirmation = app.alerts[Self.deleteConfirmationTitle]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.buttons["Delete"].tap()

        // The success alert rises over Settings, which stays open under it.
        let success = app.alerts[Self.deleteSuccessTitle]
        XCTAssertTrue(success.waitForExistence(timeout: 5), "a confirmed deletion says so")
        XCTAssertTrue(success.staticTexts["It's been removed from this phone and from Time it's server."].exists)
        XCTAssertEqual(success.buttons.count, 1, "one button")
        XCTAssertTrue(success.buttons["OK"].exists)
        XCTAssertTrue(app.navigationBars["Settings"].exists, "Settings is still open under the alert")
        attachScreenshot(app, named: "delete-my-data-success-alert")
        success.buttons["OK"].tap()

        XCTAssertTrue(success.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.navigationBars["Settings"].waitForNonExistence(timeout: 5), "OK closes Settings")
        XCTAssertTrue(app.buttons["addActivitiesButton"].waitForExistence(timeout: 5),
                      "the app returns to its first-launch dashboard")
        XCTAssertTrue(app.staticTexts["firstLaunchMessage"].exists)
        XCTAssertEqual(cardCount(in: app), 0)
        XCTAssertTrue(waitForSwitchValue(probe("uitest.eraseCalls", in: app), "1"),
                      "the wipe followed exactly one erase call")

        // Relaunch WITHOUT the reset or the seed: the wipe was stored.
        app.terminate()
        let relaunched = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_LOCATION"])
        XCTAssertTrue(relaunched.buttons["addActivitiesButton"].waitForExistence(timeout: 5),
                      "still the first-launch dashboard after a relaunch")
        XCTAssertEqual(cardCount(in: relaunched), 0)
    }

    func testDeleteMyDataFailureSaysSoAndKeepsEverything() {
        var app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE",
                                        "UITEST_LOCATION", "UITEST_ERASE_FAIL"])
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))
        // A home too, so its survival can be checked after a relaunch.
        setHomeThroughSettings("Dubai Marina", in: app)
        closeLocationScreen(in: app)

        scrollToSettingsRow("settings.deleteMyData", in: app).tap()
        let confirmation = app.alerts[Self.deleteConfirmationTitle]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.buttons["Delete"].tap()

        let failure = app.alerts["Couldn't delete your data"]
        XCTAssertTrue(failure.waitForExistence(timeout: 5), "a failed erase says so")
        XCTAssertTrue(failure.staticTexts["Check your connection and try again. Nothing was deleted."].exists)
        XCTAssertFalse(app.alerts[Self.deleteSuccessTitle].exists, "a failure never shows the success alert")
        XCTAssertEqual(failure.buttons.count, 1)
        failure.buttons["OK"].tap()

        XCTAssertTrue(failure.waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.alerts[Self.deleteSuccessTitle].waitForExistence(timeout: 1),
                       "and none follows it")
        XCTAssertTrue(app.buttons["settings.deleteMyData"].isEnabled, "the row is usable again — no automatic retry")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5), "nothing was deleted")
        XCTAssertTrue(valueStays(probe("uitest.eraseCalls", in: app), "1", for: 1), "one call, no retry")

        // Relaunch WITHOUT the reset or the seed: nothing was deleted from storage either.
        app.terminate()
        app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_LOCATION"])
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5), "the Activities survive a relaunch")
        XCTAssertTrue(app.buttons["card.fishing-lite"].exists)
        XCTAssertTrue(waitForHeaderName("DUBAI MARINA", in: app), "and so does the home")
    }

    /// A timeout may have reached the server, so the alert must not claim
    /// that nothing was deleted — and the phone still deletes nothing.
    func testDeleteMyDataTimeoutSaysItCouldNotConfirmAndKeepsEverything() {
        var app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE",
                                        "UITEST_LOCATION", "UITEST_ERASE_TIMEOUT"])
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5))

        openDeleteMyDataRow(app).tap()
        let confirmation = app.alerts[Self.deleteConfirmationTitle]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.buttons["Delete"].tap()

        let failure = app.alerts["Couldn't delete your data"]
        XCTAssertTrue(failure.waitForExistence(timeout: 5), "a timed-out erase says so")
        XCTAssertTrue(failure.staticTexts["Time it couldn't confirm the deletion. Check your connection and try again."].exists)
        XCTAssertFalse(failure.staticTexts["Check your connection and try again. Nothing was deleted."].exists)
        XCTAssertFalse(app.alerts[Self.deleteSuccessTitle].exists, "a failure never shows the success alert")
        XCTAssertEqual(failure.buttons.count, 1)
        failure.buttons["OK"].tap()

        XCTAssertTrue(failure.waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.alerts[Self.deleteSuccessTitle].waitForExistence(timeout: 1),
                       "and none follows it")
        XCTAssertTrue(app.buttons["settings.deleteMyData"].isEnabled, "the row is usable again — no automatic retry")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5), "nothing was deleted")
        XCTAssertTrue(valueStays(probe("uitest.eraseCalls", in: app), "1", for: 1), "one call, no retry")

        app.terminate()
        app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_LOCATION"])
        XCTAssertTrue(app.buttons["card.cycling"].waitForExistence(timeout: 5), "the Activities survive a relaunch")
        XCTAssertTrue(app.buttons["card.fishing-lite"].exists)
    }

    func testSuggestionSheetHappyPathSendsConfirmsAndDismisses() {
        let app = launchApp()

        openFeedback(app, row: "settings.feedback.suggestion")

        let editor = app.textViews["feedback.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5), "the sheet opens on a text editor")
        XCTAssertTrue(app.staticTexts["feedback.note"].exists, "the owner's note sits above it")
        let send = app.buttons["feedback.send"]
        XCTAssertFalse(send.isEnabled, "an empty message cannot send")
        editor.tap()
        editor.typeText("Add wind direction to the cards")
        XCTAssertTrue(send.isEnabled)
        send.tap()
        // Polled with `exists`: over the Settings sheet, waitForExistence
        // missed the 1.2 s confirmation every time, while a direct read
        // sees it.
        let confirmation = app.staticTexts["feedback.success"]
        let deadline = Date().addingTimeInterval(5)
        var confirmed = confirmation.exists
        while !confirmed && Date() < deadline {
            confirmed = confirmation.exists
        }
        XCTAssertTrue(confirmed, "success shows a brief confirmation")
        XCTAssertTrue(app.staticTexts["feedback.success"].waitForNonExistence(timeout: 5),
                      "then the sheet dismisses itself")
        XCTAssertTrue(app.buttons["settings.feedback.suggestion"].isHittable, "back on the Feedback page")
        app.leaveSettingsPage()
        app.buttons["Done"].tap()
        XCTAssertTrue(waitForSwitchValue(probe("uitest.lastFeedback", in: app),
                                         "suggestion: Add wind direction to the cards"),
                      "the typed text was sent, as a suggestion")
    }

    func testLikedSendFailureKeepsTypedTextAndOffersRetry() {
        let app = launchApp(arguments: ["UITEST_MOCK_SUCCESS", "UITEST_RESET", "UITEST_SEED_LIVE",
                                        "UITEST_LOCATION", "UITEST_FEEDBACK_FAIL"])

        openFeedback(app, row: "settings.feedback.liked")

        let editor = app.textViews["feedback.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        editor.typeText("Keep this text")
        app.buttons["feedback.send"].tap()

        XCTAssertTrue(app.staticTexts["feedback.error"].waitForExistence(timeout: 5),
                      "the non-204 surfaces its error")
        XCTAssertEqual(editor.value as? String, "Keep this text", "a typed note is never discarded")
        XCTAssertTrue(app.buttons["feedback.send"].isEnabled, "Send stays as the retry")
        XCTAssertFalse(app.staticTexts["feedback.success"].exists)
        app.buttons["feedback.cancel"].tap()
        // The sheet closes onto the Feedback page; the close control is on the root.
        app.leaveSettingsPage()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(waitForSwitchValue(probe("uitest.lastFeedback", in: app), "liked: Keep this text"),
                      "the typed text was sent, as a liked note")
    }
}
