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
                                                  showsCheckmark: false, isUsable: true,
                                                  tap: .clearPickedCity))
    }

    func testWithNoCityPickedAndLocationAllowedTheRowShowsOnlyATick() {
        XCTAssertEqual(
            CityPickerRules.useCurrentLocationRow(homeName: nil, authorization: .authorizedWhenInUse),
            CityPickerRules.UseCurrentLocationRow(subtitle: nil, linkText: nil,
                                                  showsCheckmark: true, isUsable: true,
                                                  tap: .clearPickedCity))
    }

    func testAlwaysAllowedGetsTheTickToo() {
        XCTAssertEqual(
            CityPickerRules.useCurrentLocationRow(homeName: nil, authorization: .authorizedAlways),
            CityPickerRules.UseCurrentLocationRow(subtitle: nil, linkText: nil,
                                                  showsCheckmark: true, isUsable: true,
                                                  tap: .clearPickedCity))
    }

    func testBeforePermissionIsAskedTheRowShowsNothingExtra() {
        XCTAssertEqual(
            CityPickerRules.useCurrentLocationRow(homeName: nil, authorization: .notDetermined),
            CityPickerRules.UseCurrentLocationRow(subtitle: nil, linkText: nil,
                                                  showsCheckmark: false, isUsable: true,
                                                  tap: .clearPickedCity))
    }

    func testWhenDeniedTheRowIsNotUsableSaysOffAndOffersOpenSettings() {
        XCTAssertEqual(
            CityPickerRules.useCurrentLocationRow(homeName: nil, authorization: .denied),
            CityPickerRules.UseCurrentLocationRow(subtitle: "Off", linkText: "Open Settings",
                                                  showsCheckmark: false, isUsable: false,
                                                  tap: .openSystemSettings))
    }

    func testWhenDeniedWithACityPickedTheRowStillSaysOffAndNeverOffersToDropTheCity() {
        XCTAssertEqual(
            CityPickerRules.useCurrentLocationRow(homeName: "Paris", authorization: .denied),
            CityPickerRules.UseCurrentLocationRow(subtitle: "Off", linkText: "Open Settings",
                                                  showsCheckmark: false, isUsable: false,
                                                  tap: .openSystemSettings))
    }

    func testWhenRestrictedTheRowIsNotUsableSaysRestrictedAndDoesNothing() {
        XCTAssertEqual(
            CityPickerRules.useCurrentLocationRow(homeName: nil, authorization: .restricted),
            CityPickerRules.UseCurrentLocationRow(subtitle: "Restricted", linkText: nil,
                                                  showsCheckmark: false, isUsable: false,
                                                  tap: .nothing))
    }

    func testWhenRestrictedWithACityPickedTheRowNeverOffersToDropTheCity() {
        let row = CityPickerRules.useCurrentLocationRow(homeName: "Paris", authorization: .restricted)
        XCTAssertEqual(row.tap, .nothing)
        XCTAssertFalse(row.isUsable)
    }

    func testABlankPickedCityNameIsNotACityToReplace() {
        XCTAssertEqual(
            CityPickerRules.useCurrentLocationRow(homeName: "   ", authorization: .authorizedWhenInUse),
            CityPickerRules.UseCurrentLocationRow(subtitle: nil, linkText: nil,
                                                  showsCheckmark: true, isUsable: true,
                                                  tap: .clearPickedCity))
    }

    func testTheRowIsUsableForExactlyTheStatusesThatTheNeverDropRuleAllows() {
        // The never-drop rule lives in HomeLocationStatus; the row must agree
        // with it for every status, not decide denied and restricted itself.
        let statuses: [CLAuthorizationStatus] = [.notDetermined, .restricted, .denied,
                                                 .authorizedAlways, .authorizedWhenInUse]
        let usable = statuses.filter {
            CityPickerRules.useCurrentLocationRow(homeName: nil, authorization: $0).isUsable
        }
        XCTAssertEqual(Set(usable), [.notDetermined, .authorizedAlways, .authorizedWhenInUse])
    }

    // MARK: result rows
    //
    // The countries are passed in by hand, as the device would word them.

    private let countries: Set<String> = ["France", "United States", "Canada", "Thailand"]
    private let paris = SavedLocation(name: "Paris", lat: 48.86, lon: 2.35, region: "France")

    private func row(_ place: SavedLocation, home: SavedLocation? = nil) -> CityPickerRules.CityResultRow {
        CityPickerRules.resultRow(for: place, pickedHome: home, countryNames: countries)
    }

    func testACityWithOnlyACountryShowsTheCountryBeforeTheCity() {
        XCTAssertEqual(
            row(paris),
            CityPickerRules.CityResultRow(countryPrefix: "France", city: "Paris",
                                          trailingRegion: nil, isPickedHome: false))
    }

    func testAStateAndCountryShowTheCountryBeforeTheCityAndTheStateOnTheRight() {
        let texas = SavedLocation(name: "Paris", lat: 33.66, lon: -95.55, region: "Texas, United States")
        XCTAssertEqual(
            row(texas),
            CityPickerRules.CityResultRow(countryPrefix: "United States", city: "Paris",
                                          trailingRegion: "Texas", isPickedHome: false))
    }

    func testAProvinceAndCountryAreSplitTheSameWay() {
        let ontario = SavedLocation(name: "Toronto", lat: 43.65, lon: -79.38, region: "Ontario, Canada")
        XCTAssertEqual(
            row(ontario),
            CityPickerRules.CityResultRow(countryPrefix: "Canada", city: "Toronto",
                                          trailingRegion: "Ontario", isPickedHome: false))
    }

    func testAThreePartRegionShowsTheCountryBeforeTheCityAndTheOtherTwoPartsOnTheRight() {
        // A neighbourhood result carries its city, its state and its country.
        let neighbourhood = SavedLocation(name: "Bang O", lat: 13.8, lon: 100.5,
                                          region: "Bangkok, Krung Thep, Thailand")
        XCTAssertEqual(
            row(neighbourhood),
            CityPickerRules.CityResultRow(countryPrefix: "Thailand", city: "Bang O",
                                          trailingRegion: "Bangkok, Krung Thep", isPickedHome: false))
    }

    func testARegionThatEndsInAStateNotACountryIsShownWholeOnTheRight() {
        // "Texas" alone: nothing in the string says it is a state, but it is
        // not a country the device knows, so it must not be printed as one.
        let texasOnly = SavedLocation(name: "Paris", lat: 33.66, lon: -95.55, region: "Texas")
        XCTAssertEqual(
            row(texasOnly),
            CityPickerRules.CityResultRow(countryPrefix: nil, city: "Paris",
                                          trailingRegion: "Texas", isPickedHome: false))
    }

    func testAMultiPartRegionWhoseLastPartIsNotACountryIsShownWholeOnTheRight() {
        let unknownEnd = SavedLocation(name: "Paris", lat: 33.66, lon: -95.55, region: "Lamar County, Texas")
        XCTAssertEqual(
            row(unknownEnd),
            CityPickerRules.CityResultRow(countryPrefix: nil, city: "Paris",
                                          trailingRegion: "Lamar County, Texas", isPickedHome: false))
    }

    func testTheCountryIsRecognisedWhateverItsCase() {
        let lower = SavedLocation(name: "Paris", lat: 48.86, lon: 2.35, region: "france")
        XCTAssertEqual(row(lower).countryPrefix, "france")
    }

    func testAResultWithNoRegionShowsTheCityAlone() {
        let bare = SavedLocation(name: "Dubai", lat: 25.2, lon: 55.27)
        XCTAssertEqual(
            row(bare),
            CityPickerRules.CityResultRow(countryPrefix: nil, city: "Dubai",
                                          trailingRegion: nil, isPickedHome: false))
    }

    func testTheCityAlreadyPickedAsHomeGetsTheTick() {
        XCTAssertTrue(row(paris, home: paris).isPickedHome)
    }

    func testAnotherPlaceWithTheSameNameIsNotTheHome() {
        let otherParis = SavedLocation(name: "Paris", lat: 33.66, lon: -95.55, region: "France")
        XCTAssertFalse(row(otherParis, home: paris).isPickedHome)
    }

    func testNoPickedCityMeansNoTick() {
        XCTAssertFalse(row(paris).isPickedHome)
    }

    // MARK: the country names

    /// Countries chosen from the start, the middle and the end of the
    /// alphabet, so a list cut short fails.
    private let sampleCountriesInEnglish = [
        "Argentina", "Brazil", "France", "Japan", "Peru", "Spain", "Sweden",
        "United States", "Uruguay", "Vietnam", "Yemen", "Zambia", "Zimbabwe",
    ]

    func testTheEnglishListHoldsEveryCountryFromAToZ() {
        let names = CityPickerRules.countryNames(forLanguages: ["en"])
        for country in sampleCountriesInEnglish {
            XCTAssertTrue(names.contains(country), "\(country) is missing")
        }
    }

    func testTheEnglishListHoldsAllTheIsoCountries() {
        // ISO 3166 has 249 codes; a handful may have no name in a language.
        XCTAssertGreaterThanOrEqual(CityPickerRules.countryNames(forLanguages: ["en"]).count, 240)
    }

    func testAPhoneSetToArabicGetsTheArabicNamesAndStillTheEnglishOnes() {
        let names = CityPickerRules.countryNames(forLanguages: ["ar"])
        XCTAssertTrue(names.contains("فرنسا"), "France in Arabic")
        XCTAssertTrue(names.contains("France"), "English is always added")
    }

    func testEveryPreferredLanguageIsRead() {
        let names = CityPickerRules.countryNames(forLanguages: ["ar", "fr"])
        XCTAssertTrue(names.contains("فرنسا"))
        XCTAssertTrue(names.contains("Allemagne"), "Germany in French")
    }

    func testAnEmptyOrBlankCountryNameIsNeverInTheList() {
        // A region with no name in a language must not put "" in the list:
        // an empty name would match the empty text after a trailing comma.
        let names = CityPickerRules.countryNames(forLanguages: ["xx"]) { _, regionCode in
            switch regionCode {
            case "FR": return "Frankland"
            case "DE": return ""
            case "IT": return "   "
            default: return nil
            }
        }
        XCTAssertTrue(names.contains("Frankland"))
        XCTAssertFalse(names.contains(""))
        XCTAssertFalse(names.contains("   "))
    }

    func testACountryNameIsStoredWithoutTheSpacesAroundIt() {
        let names = CityPickerRules.countryNames(forLanguages: ["xx"]) { _, regionCode in
            regionCode == "FR" ? "  Frankland \n" : nil
        }
        XCTAssertEqual(names, ["Frankland"])
        XCTAssertFalse(names.contains("  Frankland \n"))
    }

    func testAPhoneAlreadySetToEnglishIsAskedForEnglishOnce() {
        var asked: [String] = []
        _ = CityPickerRules.countryNames(forLanguages: ["en"]) { language, regionCode in
            if regionCode == "FR" { asked.append(language) }
            return nil
        }
        XCTAssertEqual(asked, ["en"], "English is added only when the phone's list lacks it")
    }

    func testALanguageListedTwiceIsAskedOnce() {
        var asked: [String] = []
        _ = CityPickerRules.countryNames(forLanguages: ["xx", "xx"]) { language, regionCode in
            if regionCode == "FR" { asked.append(language) }
            return nil
        }
        XCTAssertEqual(asked, ["xx", "en"])
    }

    func testTheNameProviderIsAskedOnceForEachLanguageAndRegion() {
        var asked: [String] = []
        _ = CityPickerRules.countryNames(forLanguages: ["xx"]) { language, regionCode in
            if regionCode == "FR" { asked.append(language) }
            return nil
        }
        XCTAssertEqual(asked.sorted(), ["en", "xx"], "the given language, then English")
    }

    func testTheDeviceListAlwaysHoldsTheEnglishNamesWhateverTheDeviceLanguage() {
        for country in sampleCountriesInEnglish {
            XCTAssertTrue(CityPickerRules.deviceCountryNames.contains(country), "\(country) is missing")
        }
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
