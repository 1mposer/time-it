import XCTest
@testable import TimeIt

/// The city search's "Use current location" row is taller when it carries a
/// second line ("Replaces Paris", "Off · Open Settings"): the approved frames
/// draw that card 66 dark / 65 light, a row of 64 = 13 + 38 + 13. A one-line
/// row keeps 12 above and below.
final class CityPickerLayoutMetricsTests: XCTestCase {

    func testAOneLineRowKeepsTwelveAboveAndBelow() {
        XCTAssertEqual(CityPickerLayoutMetrics.rowVerticalPadding(hasSecondLine: false), 12)
    }

    func testATwoLineRowTakesThirteenAboveAndBelow() {
        XCTAssertEqual(CityPickerLayoutMetrics.rowVerticalPadding(hasSecondLine: true), 13)
    }

    func testATwoLineRowIsSixtyFourTallAsTheFrameDrawsIt() {
        let height = CityPickerLayoutMetrics.twoLineRowVerticalPadding * 2 + CityPickerLayoutMetrics.twoLineWordsHeight
        XCTAssertEqual(height, 64)
    }
}
