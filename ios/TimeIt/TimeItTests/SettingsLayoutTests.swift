import XCTest
@testable import TimeIt

/// Pins the arrangement of the new Settings page (PR-076): which rows sit in
/// which card, in which order, their wording, their glyphs and where each
/// one leads. No screen is needed: the view only draws this model.
final class SettingsLayoutTests: XCTestCase {

    func testRootCardsAreInTheApprovedOrder() {
        XCTAssertEqual(SettingsRootLayout.cards, [
            [.home],
            [.notifications, .windSpeed, .appearance],
            [.feedback, .version, .privacyPolicy, .locationPolicy, .credits],
        ])
    }

    func testEveryRootRowAppearsInExactlyOneCard() {
        let placedRows = SettingsRootLayout.cards.flatMap { $0 }
        XCTAssertEqual(placedRows.count, SettingsRootRow.allCases.count)
        XCTAssertEqual(Set(placedRows), Set(SettingsRootRow.allCases))
    }

    /// Existing words stay as they are; only Feedback, Location Policy and
    /// Credits are new.
    func testRootRowTitles() {
        let titles = Dictionary(uniqueKeysWithValues: SettingsRootRow.allCases.map { ($0, $0.title) })
        XCTAssertEqual(titles, [
            .home: "Home",
            .notifications: "Notifications",
            .windSpeed: "Wind speed",
            .appearance: "Appearance",
            .feedback: "Feedback",
            .version: "Version",
            .privacyPolicy: "Privacy Policy",
            .locationPolicy: "Location Policy",
            .credits: "Credits",
        ])
    }

    /// The round-2 report's icon table, and each one must be a real SF Symbol.
    func testRootRowGlyphsAreTheApprovedSymbols() {
        let symbols = Dictionary(uniqueKeysWithValues: SettingsRootRow.allCases.map { ($0, $0.symbol) })
        XCTAssertEqual(symbols, [
            .home: "house",
            .notifications: "bell",
            .windSpeed: "wind",
            .appearance: "circle.lefthalf.filled",
            .feedback: "bubble.left",
            .version: "info.circle",
            .privacyPolicy: "lock",
            .locationPolicy: "location",
            .credits: "doc.text",
        ])
        for row in SettingsRootRow.allCases {
            XCTAssertNotNil(UIImage(systemName: row.symbol), "\(row) needs a real SF Symbol")
        }
    }

    func testFeedbackRowsKeepTheirWordsAndGlyphs() {
        XCTAssertEqual(FeedbackKind.allCases.map(\.title), ["Send a suggestion", "What have you liked?"])
        XCTAssertEqual(FeedbackKind.allCases.map(\.symbol), ["lightbulb", "heart"])
    }

    func testRowsThatOpenAPageNameIt() {
        let pages = Dictionary(uniqueKeysWithValues: SettingsRootRow.allCases.map { ($0, $0.page) })
        XCTAssertEqual(pages, [
            .home: .location,
            .notifications: .notifications,
            .windSpeed: .windSpeed,
            .appearance: nil,
            .feedback: .feedback,
            .version: nil,
            .privacyPolicy: nil,
            .locationPolicy: .locationPolicy,
            .credits: .credits,
        ])
    }

    /// Owner ruling 19 December: from Settings the Location screen is a page
    /// of Settings, pushed with the back arrow like Notifications.
    func testTheHomeRowOpensTheLocationPage() {
        XCTAssertEqual(SettingsRootRow.home.page, .location)
        XCTAssertEqual(SettingsRootRow.allCases.filter { $0.page == .location }, [.home])
    }

    func testSubPageTitles() {
        XCTAssertEqual(SettingsPage.notifications.title, "Notifications")
        XCTAssertEqual(SettingsPage.windSpeed.title, "Wind speed")
        XCTAssertEqual(SettingsPage.feedback.title, "Feedback")
        XCTAssertEqual(SettingsPage.locationPolicy.title, "Location Policy")
        XCTAssertEqual(SettingsPage.credits.title, "Credits")
        XCTAssertEqual(SettingsPage.location.title, "Location")
        XCTAssertEqual(SettingsPage.allCases.count, 6)
    }

    /// A chevron where a page opens, an outward arrow for the web page,
    /// nothing on a plain value row.
    func testTrailingGlyphs() {
        for row in SettingsRootRow.allCases where row.page != nil {
            XCTAssertEqual(row.accessory, .chevron, "\(row) opens a page")
        }
        XCTAssertEqual(SettingsRootRow.privacyPolicy.accessory, .externalLink)
        XCTAssertEqual(SettingsRootRow.version.accessory, .noAccessory)
        XCTAssertEqual(SettingsRootRow.appearance.accessory, .noAccessory)
        XCTAssertEqual(SettingsRowAccessory.chevron.symbol, "chevron.right")
        XCTAssertEqual(SettingsRowAccessory.externalLink.symbol, "arrow.up.right")
        XCTAssertNil(SettingsRowAccessory.noAccessory.symbol)
    }

    /// The identifiers the UI tests (and VoiceOver users of switch control)
    /// find rows by: today's names stay, new page rows get one each.
    func testRowIdentifiers() {
        XCTAssertEqual(SettingsRootRow.home.accessibilityIdentifier, "settings.row.home")
        XCTAssertEqual(SettingsRootRow.notifications.accessibilityIdentifier, "settings.row.notifications")
        XCTAssertEqual(SettingsRootRow.windSpeed.accessibilityIdentifier, "settings.row.windSpeed")
        XCTAssertEqual(SettingsRootRow.feedback.accessibilityIdentifier, "settings.row.feedback")
        XCTAssertEqual(SettingsRootRow.locationPolicy.accessibilityIdentifier, "settings.row.locationPolicy")
        XCTAssertEqual(SettingsRootRow.credits.accessibilityIdentifier, "settings.row.credits")
        XCTAssertEqual(SettingsRootRow.privacyPolicy.accessibilityIdentifier, "settings.privacyPolicy")
        XCTAssertEqual(SettingsRootRow.version.accessibilityIdentifier, "settings.version")
        XCTAssertNil(SettingsRootRow.appearance.accessibilityIdentifier,
                     "the segment inside the row already carries settings.appearance")
    }

    /// Owner ruling 2026-12-18: the gap between Settings cards stays 16.
    func testCardGapIsSixteen() {
        XCTAssertEqual(SettingsLayoutMetrics.cardGap, 16)
    }

    /// The divider starts under the words: row inset 16 + the icon column
    /// (24 at the Large text size, larger as the text grows) + the 12-point
    /// icon-to-title gap. A stacked row has no icon beside its words, so the
    /// divider starts at the inset.
    func testDividerStartsUnderTheWordsAtEveryTextSize() {
        XCTAssertEqual(SettingsLayoutMetrics.dividerLeadingInset(rowIsStacked: false, iconColumnWidth: 24), 52)
        XCTAssertEqual(SettingsLayoutMetrics.dividerLeadingInset(rowIsStacked: false, iconColumnWidth: 30), 58)
        XCTAssertGreaterThan(SettingsLayoutMetrics.dividerLeadingInset(rowIsStacked: false, iconColumnWidth: 30),
                             SettingsLayoutMetrics.dividerLeadingInset(rowIsStacked: false, iconColumnWidth: 24))
        XCTAssertEqual(SettingsLayoutMetrics.dividerLeadingInset(rowIsStacked: true, iconColumnWidth: 44), 16)
    }

    /// The Notifications switch row keeps the drawn height whatever size the
    /// system draws its switch: 14 above and below the drawn 31-point switch.
    func testSwitchRowKeepsTheDrawnHeight() {
        XCTAssertEqual(SettingsLayoutMetrics.switchRowHeight, 59)
    }
}

/// The on-close rule of the Location page: leaving it without a home picked
/// cancels the pending notifications opt-in. "Left" is read from the
/// Settings page stack, so pushing the city search over it is no leave.
final class SettingsNavigationTests: XCTestCase {

    func testPoppingTheLocationPageLeavesIt() {
        XCTAssertTrue(SettingsNavigation.leftTheLocationPage(pagesBefore: [.location], pagesAfter: []))
    }

    func testAStackThatStillHoldsTheLocationPageHasNotLeftIt() {
        // The city search is pushed over the page without changing this stack.
        XCTAssertFalse(SettingsNavigation.leftTheLocationPage(pagesBefore: [.location], pagesAfter: [.location]))
    }

    func testOpeningTheLocationPageIsNoLeave() {
        XCTAssertFalse(SettingsNavigation.leftTheLocationPage(pagesBefore: [], pagesAfter: [.location]))
    }

    func testPoppingTheLocationPageFromUnderAnotherPageLeavesIt() {
        XCTAssertTrue(SettingsNavigation.leftTheLocationPage(pagesBefore: [.location, .notifications],
                                                             pagesAfter: [.notifications]))
    }

    func testPoppingTheLocationPageFromTheTopOfALongerStackLeavesIt() {
        XCTAssertTrue(SettingsNavigation.leftTheLocationPage(pagesBefore: [.notifications, .location],
                                                             pagesAfter: [.notifications]))
    }

    func testAStackThatStillHoldsTheLocationPageAtAnotherPlaceHasNotLeftIt() {
        XCTAssertFalse(SettingsNavigation.leftTheLocationPage(pagesBefore: [.location],
                                                              pagesAfter: [.location, .notifications]))
    }

    func testLeavingAnotherPageIsNoLeaveOfTheLocationPage() {
        XCTAssertFalse(SettingsNavigation.leftTheLocationPage(pagesBefore: [.notifications], pagesAfter: []))
    }
}
