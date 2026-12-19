import XCTest
@testable import TimeIt

/// The page frame Settings and the Location screens share: how much space a
/// page leaves above its first element so that element sits where the
/// approved frame puts it under the bar's round controls, and how far a
/// card keeps its rows inside its edge. Frame values are read from the
/// approved frames and written out here by hand.
final class RethinkPageTests: XCTestCase {

    // MARK: the first element under the bar's controls

    func testBelowIOS26ThePageLeavesTheWholeFrameGap() {
        XCTAssertEqual(RethinkPage.topPadding(gapBelowBarControls: 16, barReachesBelowItsControls: false), 16)
        XCTAssertEqual(RethinkPage.topPadding(gapBelowBarControls: 20, barReachesBelowItsControls: false), 20)
        XCTAssertEqual(RethinkPage.topPadding(gapBelowBarControls: 10, barReachesBelowItsControls: false), 10)
    }

    func testFromIOS26SettingsLeavesSixBecauseTheBarReachesTenBelowItsControls() {
        XCTAssertEqual(RethinkPage.topPadding(gapBelowBarControls: 16, barReachesBelowItsControls: true), 6)
    }

    func testFromIOS26TheLocationScreenLeavesTenForItsTwentyPointFrameGap() {
        XCTAssertEqual(RethinkPage.topPadding(gapBelowBarControls: 20, barReachesBelowItsControls: true), 10)
    }

    func testFromIOS26TheCitySearchLeavesNothingForItsTenPointFrameGap() {
        XCTAssertEqual(RethinkPage.topPadding(gapBelowBarControls: 10, barReachesBelowItsControls: true), 0)
    }

    func testAGapSmallerThanTheBarDepthNeverGoesNegative() {
        XCTAssertEqual(RethinkPage.topPadding(gapBelowBarControls: 4, barReachesBelowItsControls: true), 0)
    }

    /// Settings' first card sits 16 under the bar's round controls in the
    /// frames; every page that names no gap of its own takes it.
    func testTheUsualGapIsSettingsSixteen() {
        XCTAssertEqual(RethinkPage.usualGapBelowBarControls, 16)
    }

    func testTheBarDepthIsTheTenPointsMeasuredOnIOS26() {
        XCTAssertEqual(RethinkPage.barDepthBelowControlsFromIOS26, 10)
    }

    // MARK: the card edge

    /// The frames keep a card's rows inside its edge stroke: 1 point in
    /// dark, 0.5 in light, above the first row and below the last (read live:
    /// a dark card is its row plus 2, a light one its row plus 1).
    func testACardKeepsItsRowsInsideItsEdge() {
        XCTAssertEqual(RethinkPage.cardEdgeInset(isDarkAppearance: true), 1)
        XCTAssertEqual(RethinkPage.cardEdgeInset(isDarkAppearance: false), 0.5)
    }
}
