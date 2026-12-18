import XCTest
@testable import TimeIt

/// The Location screen's symbols are all real SF Symbols (criterion 3: SF
/// Symbols only).
final class LocationScreenCopyTests: XCTestCase {

    func testEverySymbolIsARealSystemSymbol() {
        let symbols = [
            LocationScreenCopy.usingCurrentLocationSymbol, LocationScreenCopy.findingSymbol,
            LocationScreenCopy.homeSymbol, LocationScreenCopy.noLocationSymbol,
            LocationScreenCopy.changeLocationSymbol, LocationScreenCopy.rowChevronSymbol,
            LocationScreenCopy.closeSymbol, LocationScreenCopy.searchFieldSymbol,
            LocationScreenCopy.pickedCitySymbol, LocationScreenCopy.useCurrentLocationSymbol,
            LocationScreenCopy.openSettingsArrowSymbol,
        ]
        for symbol in symbols {
            XCTAssertNotNil(UIImage(systemName: symbol), "\(symbol) is not an SF Symbol")
        }
    }

    func testTheUseCurrentLocationRowCarriesTheFilledLocationGlyph() {
        XCTAssertEqual(LocationScreenCopy.useCurrentLocationSymbol, "location.fill")
    }
}
