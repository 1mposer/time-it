import XCTest
@testable import TimeIt

/// The city search's "Use current location" row is taller when it carries a
/// second line ("Replaces Paris", "Off · Open Settings"): the approved frames
/// draw that card 66 dark / 65 light, a row of 64. On a phone at the default
/// text size the two lines of words take 42 (the system line heights of the
/// body and footnote styles plus the 2-point gap), not the frame's 38, so
/// the padding is 11 above and below: 11 + 42 + 11 = 64. A one-line row
/// keeps 12 above and below.
final class CityPickerLayoutMetricsTests: XCTestCase {

    func testAOneLineRowKeepsTwelveAboveAndBelow() {
        XCTAssertEqual(CityPickerLayoutMetrics.rowVerticalPadding(hasSecondLine: false), 12)
    }

    func testATwoLineRowTakesElevenAboveAndBelow() {
        XCTAssertEqual(CityPickerLayoutMetrics.rowVerticalPadding(hasSecondLine: true), 11)
    }

    func testTheTwoLinesOfWordsAreFortyTwoTallOnAPhone() {
        XCTAssertEqual(CityPickerLayoutMetrics.twoLineWordsHeight, 42)
    }

    func testATwoLineRowIsSixtyFourTallAsTheFrameDrawsIt() {
        let height = CityPickerLayoutMetrics.twoLineRowVerticalPadding * 2 + CityPickerLayoutMetrics.twoLineWordsHeight
        XCTAssertEqual(height, 64)
    }
}
