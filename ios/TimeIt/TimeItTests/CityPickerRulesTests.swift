import CoreLocation
import XCTest
@testable import TimeIt

/// Set Location (the city search): the "Use current location" row, the
/// result rows and the words under the search field. Expected values come
/// from the approved frames, written out by hand.
final class CityPickerRulesTests: XCTestCase {

    // MARK: "Use current location" row

    func testWithACityPickedTheRowSaysItReplacesThatCity() {
        XCTAssertEqual(
            CityPickerRules.useCurrentLocationRow(homeName: "Paris", authorization: .authorizedWhenInUse),
            CityPickerRules.UseCurrentLocationRow(subtitle: "Replaces Paris", linkText: nil,
                                                  showsCheckmark: false, tap: .clearPickedCity))
    }

    func testWithNoCityPickedAndLocationAllowedTheRowShowsOnlyATick() {
        XCTAssertEqual(
            CityPickerRules.useCurrentLocationRow(homeName: nil, authorization: .authorizedWhenInUse),
            CityPickerRules.UseCurrentLocationRow(subtitle: nil, linkText: nil,
                                                  showsCheckmark: true, tap: .clearPickedCity))
    }

    func testBeforePermissionIsAskedTheRowShowsNothingExtra() {
        XCTAssertEqual(
            CityPickerRules.useCurrentLocationRow(homeName: nil, authorization: .notDetermined),
            CityPickerRules.UseCurrentLocationRow(subtitle: nil, linkText: nil,
                                                  showsCheckmark: false, tap: .clearPickedCity))
    }

    func testWhenDeniedTheRowSaysOffAndOffersOpenSettings() {
        XCTAssertEqual(
            CityPickerRules.useCurrentLocationRow(homeName: nil, authorization: .denied),
            CityPickerRules.UseCurrentLocationRow(subtitle: "Off", linkText: "Open Settings",
                                                  showsCheckmark: false, tap: .openSystemSettings))
    }

    func testWhenDeniedWithACityPickedTheRowStillSaysOffAndNeverOffersToDropTheCity() {
        XCTAssertEqual(
            CityPickerRules.useCurrentLocationRow(homeName: "Paris", authorization: .denied),
            CityPickerRules.UseCurrentLocationRow(subtitle: "Off", linkText: "Open Settings",
                                                  showsCheckmark: false, tap: .openSystemSettings))
    }

    func testWhenRestrictedTheRowSaysRestrictedAndDoesNothing() {
        XCTAssertEqual(
            CityPickerRules.useCurrentLocationRow(homeName: nil, authorization: .restricted),
            CityPickerRules.UseCurrentLocationRow(subtitle: "Restricted", linkText: nil,
                                                  showsCheckmark: false, tap: .nothing))
    }

    func testWhenRestrictedWithACityPickedTheRowNeverOffersToDropTheCity() {
        XCTAssertEqual(
            CityPickerRules.useCurrentLocationRow(homeName: "Paris", authorization: .restricted).tap,
            .nothing)
    }

    // MARK: result rows

    private let paris = SavedLocation(name: "Paris", lat: 48.86, lon: 2.35, region: "France")

    func testACityWithOnlyACountryShowsTheCountryBeforeTheCity() {
        XCTAssertEqual(
            CityPickerRules.resultRow(for: paris, pickedHome: nil),
            CityPickerRules.CityResultRow(countryPrefix: "France", city: "Paris",
                                          trailingRegion: nil, isPickedHome: false))
    }

    func testAStateAndCountryShowTheCountryBeforeTheCityAndTheStateOnTheRight() {
        let texas = SavedLocation(name: "Paris", lat: 33.66, lon: -95.55, region: "Texas, United States")
        XCTAssertEqual(
            CityPickerRules.resultRow(for: texas, pickedHome: nil),
            CityPickerRules.CityResultRow(countryPrefix: "United States", city: "Paris",
                                          trailingRegion: "Texas", isPickedHome: false))
    }

    func testAProvinceAndCountryAreSplitTheSameWay() {
        let ontario = SavedLocation(name: "Paris", lat: 43.2, lon: -80.38, region: "Ontario, Canada")
        let row = CityPickerRules.resultRow(for: ontario, pickedHome: nil)
        XCTAssertEqual(row.countryPrefix, "Canada")
        XCTAssertEqual(row.trailingRegion, "Ontario")
        XCTAssertEqual(row.city, "Paris")
    }

    func testAResultWithNoRegionShowsTheCityAlone() {
        let bare = SavedLocation(name: "Dubai", lat: 25.2, lon: 55.27)
        XCTAssertEqual(
            CityPickerRules.resultRow(for: bare, pickedHome: nil),
            CityPickerRules.CityResultRow(countryPrefix: nil, city: "Dubai",
                                          trailingRegion: nil, isPickedHome: false))
    }

    func testTheCityAlreadyPickedAsHomeGetsTheTick() {
        XCTAssertTrue(CityPickerRules.resultRow(for: paris, pickedHome: paris).isPickedHome)
    }

    func testAnotherPlaceWithTheSameNameIsNotTheHome() {
        let otherParis = SavedLocation(name: "Paris", lat: 33.66, lon: -95.55, region: "France")
        XCTAssertFalse(CityPickerRules.resultRow(for: otherParis, pickedHome: paris).isPickedHome)
    }

    func testNoPickedCityMeansNoTick() {
        XCTAssertFalse(CityPickerRules.resultRow(for: paris, pickedHome: nil).isPickedHome)
    }

    // MARK: words under the search field

    func testAnEmptySearchSaysNoPlacesFound() {
        XCTAssertEqual(CityPickerRules.message(for: .empty), "No places found — try a different search.")
    }

    func testAFailedSearchSaysCheckTheConnection() {
        XCTAssertEqual(CityPickerRules.message(for: .errored),
                       "Search failed — check your connection and try again.")
    }

    func testNothingIsSaidBeforeASearchOrWhenPlacesWereFound() {
        XCTAssertNil(CityPickerRules.message(for: .idle))
        XCTAssertNil(CityPickerRules.message(for: .found))
    }
}
