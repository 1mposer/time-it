import XCTest
@testable import TimeIt

/// The floating "+" button, asserted without a screen: the owner's sizes and
/// spacing (spacing rule, `rad-spacing`), the bell rule, the list insets that
/// keep the closed "+" clear, and the words VoiceOver reads.
final class FloatingPlusLayoutTests: XCTestCase {
    typealias Layout = FloatingPlusLayout

    // MARK: Sizes and spacing

    func testTheOwnersApprovedSizes() {
        XCTAssertEqual(Layout.plusDiameter, 56)
        XCTAssertEqual(Layout.smallButtonDiameter, 44)
    }

    func testTheSpacingFollowsTheOwnersRule() {
        XCTAssertEqual(Layout.betweenSmallButtons, 12, "level 2: bell to Refresh, the base value")
        XCTAssertEqual(Layout.plusToSmallButtons, 16, "level 1: 12 x 1.4 = 16.8, snapped to 16")
        XCTAssertEqual(Layout.lastCardToClosedPlus, 24, "level 0: 16 x 1.4 = 22.4, snapped to 24")
        XCTAssertEqual(Layout.edgeMargin, 16, "the approved page margin")
        XCTAssertEqual(Layout.bottomMargin, 16, "matches the side margin")
    }

    func testTheSmallButtonsShareTheCentreLineOfThePlus() {
        // (56 - 44) / 2: a 44pt disc inside the 56pt column.
        XCTAssertEqual(Layout.smallButtonCentringInset, 6)
    }

    // MARK: How far the "+" rises

    func testThePlusRisesOneHundredSixteenWithTheBell() {
        // 16 (plus to small buttons) + 44 (bell) + 12 (between) + 44 (Refresh).
        XCTAssertEqual(Layout.riseWhenOpen(showsBell: true), 116)
    }

    func testThePlusRisesSixtyWithRefreshOnly() {
        // 16 (plus to small buttons) + 44 (Refresh).
        XCTAssertEqual(Layout.riseWhenOpen(showsBell: false), 60)
    }

    // MARK: Where the small buttons grow from

    func testTheSmallButtonsGrowFromTheClosedPlusCentreWithTheBell() {
        // Frame: 16 + 6 + 44 = 66 wide; 16 + 44 + 12 + 44 = 116 high.
        // Closed "+" centre: 16 + 28 = 44 from the trailing edge and from
        // the bottom edge, so 22 from the leading edge and 72 from the top.
        let anchor = Layout.closedPlusCentre(inSmallButtonsFrameWithBell: true)
        XCTAssertEqual(anchor.x, 22.0 / 66.0, accuracy: 0.0001)
        XCTAssertEqual(anchor.y, 72.0 / 116.0, accuracy: 0.0001)
    }

    func testTheSmallButtonGrowsFromTheClosedPlusCentreWithoutTheBell() {
        // Frame: 66 wide; 16 + 44 = 60 high. Centre 44 above the bottom:
        // 16 from the top.
        let anchor = Layout.closedPlusCentre(inSmallButtonsFrameWithBell: false)
        XCTAssertEqual(anchor.x, 22.0 / 66.0, accuracy: 0.0001)
        XCTAssertEqual(anchor.y, 16.0 / 60.0, accuracy: 0.0001)
    }

    // MARK: The bell

    func testTheBellShowsExactlyWhenNotificationsAreOff() {
        XCTAssertTrue(Layout.showsBell(notificationsAreOn: false))
        XCTAssertFalse(Layout.showsBell(notificationsAreOn: true))
    }

    // MARK: The list's bottom inset

    func testTheListsBottomInsetKeepsTheClosedPlusClear() {
        // The closed "+" (56) and its 16 above the safe area, plus 24 below
        // the last card.
        XCTAssertEqual(Layout.listBottomInset, 56 + 16 + 24)
    }

    // MARK: VoiceOver words (owner-approved)

    func testThePlusWords() {
        XCTAssertEqual(FloatingPlusCopy.plusLabel, "Add Activity")
        XCTAssertEqual(FloatingPlusCopy.plusValueClosed, "Closed")
        XCTAssertEqual(FloatingPlusCopy.plusValueOpen, "Open")
        XCTAssertEqual(FloatingPlusCopy.plusHintClosed, "Shows Refresh and notifications")
        XCTAssertEqual(FloatingPlusCopy.plusHintOpen, "Adds an Activity")
    }

    func testTheSmallButtonsWords() {
        XCTAssertEqual(FloatingPlusCopy.refreshLabel, "Refresh forecast")
        XCTAssertEqual(FloatingPlusCopy.bellLabel, "Turn on notifications")
        XCTAssertEqual(FloatingPlusCopy.bellHint, "Opens Settings")
    }
}
