import CoreLocation
import XCTest
@testable import TimeIt

/// The Location screen's status card: which of the six drawn states the
/// inputs give, and the title, value, icon and action each one shows.
/// Every expected value is written out here from the approved frames, never
/// built with the code under test.
final class LocationSummaryTests: XCTestCase {

    private func summary(homeName: String? = nil,
                         authorization: CLAuthorizationStatus,
                         currentTownName: String? = nil,
                         isFinding: Bool = false) -> HomeLocationStatus.Summary {
        HomeLocationStatus.summary(homeName: homeName,
                                   authorization: authorization,
                                   currentTownName: currentTownName,
                                   isFindingCurrentLocation: isFinding)
    }

    // MARK: the six drawn states

    func testUsingTheCurrentLocationShowsTheTownUnderALocationTitle() {
        XCTAssertEqual(
            summary(authorization: .authorizedWhenInUse, currentTownName: "Dubai"),
            HomeLocationStatus.Summary(state: .usingCurrentLocation, title: "Location", value: "Dubai",
                                       symbolName: "location.fill", action: .changeLocation))
    }

    func testFindingShowsFindingUnderALocationTitle() {
        XCTAssertEqual(
            summary(authorization: .authorizedWhenInUse, isFinding: true),
            HomeLocationStatus.Summary(state: .finding, title: "Location", value: "Finding…",
                                       symbolName: "location", action: .changeLocation))
    }

    func testAPickedCityShowsItUnderAHomeTitle() {
        XCTAssertEqual(
            summary(homeName: "Paris", authorization: .authorizedWhenInUse),
            HomeLocationStatus.Summary(state: .homeSet, title: "Home", value: "Paris",
                                       symbolName: "house", action: .changeLocation))
    }

    func testNotAskedShowsNotSetAndTheChooseLocationButton() {
        XCTAssertEqual(
            summary(authorization: .notDetermined),
            HomeLocationStatus.Summary(state: .notAsked, title: "Location", value: "Not set",
                                       symbolName: "location.slash", action: .chooseLocation))
    }

    func testDeniedShowsOffAndTheChooseLocationButton() {
        XCTAssertEqual(
            summary(authorization: .denied),
            HomeLocationStatus.Summary(state: .denied, title: "Location", value: "Off",
                                       symbolName: "location.slash", action: .chooseLocation))
    }

    func testRestrictedShowsRestrictedAndTheChooseLocationButton() {
        XCTAssertEqual(
            summary(authorization: .restricted),
            HomeLocationStatus.Summary(state: .restricted, title: "Location", value: "Restricted",
                                       symbolName: "location.slash", action: .chooseLocation))
    }

    // MARK: the edges

    func testAPickedCityStillWinsWhileLocationIsDenied() {
        XCTAssertEqual(
            summary(homeName: "Paris", authorization: .denied),
            HomeLocationStatus.Summary(state: .homeSet, title: "Home", value: "Paris",
                                       symbolName: "house", action: .changeLocation))
    }

    func testAPickedCityStillWinsWhileLocationIsRestricted() {
        XCTAssertEqual(summary(homeName: "Paris", authorization: .restricted).value, "Paris")
    }

    func testAPickedCityWinsWhileATownLookupIsRunning() {
        let shown = summary(homeName: "Paris", authorization: .authorizedWhenInUse, isFinding: true)
        XCTAssertEqual(shown.state, .homeSet)
        XCTAssertEqual(shown.value, "Paris")
    }

    func testAPickedCityWinsOverAKnownCurrentTown() {
        let shown = summary(homeName: "Paris", authorization: .authorizedWhenInUse, currentTownName: "Dubai")
        XCTAssertEqual(shown.state, .homeSet)
        XCTAssertEqual(shown.value, "Paris")
    }

    func testPermissionGrantedWithNoTownYetAndALookupRunningIsFinding() {
        XCTAssertEqual(summary(authorization: .authorizedAlways, currentTownName: nil, isFinding: true).value,
                       "Finding…")
    }

    func testPermissionGrantedWithNoTownAndNoLookupRunningStillSaysCurrentLocationIsInUse() {
        // The lookup failed or the place has no town; the phone's position is
        // still the one used, so the card must not claim "Finding…" forever.
        XCTAssertEqual(
            summary(authorization: .authorizedWhenInUse, currentTownName: nil, isFinding: false),
            HomeLocationStatus.Summary(state: .usingCurrentLocation, title: "Location",
                                       value: "Current location",
                                       symbolName: "location.fill", action: .changeLocation))
    }

    func testAKnownTownWinsOverALookupStillRunning() {
        // A newer lookup running while an older name is known: show the name.
        XCTAssertEqual(summary(authorization: .authorizedWhenInUse, currentTownName: "Dubai", isFinding: true).value,
                       "Dubai")
    }

    func testALeftoverTownNameIsNotShownWhileLocationIsDenied() {
        XCTAssertEqual(summary(authorization: .denied, currentTownName: "Dubai").value, "Off")
    }

    func testALeftoverTownNameIsNotShownBeforePermissionIsAsked() {
        XCTAssertEqual(summary(authorization: .notDetermined, currentTownName: "Dubai").value, "Not set")
    }

    func testABlankPickedCityNameIsNotAHome() {
        XCTAssertEqual(summary(homeName: "  ", authorization: .denied).value, "Off")
    }

    func testDeniedWhileALookupIsStillRunningReadsOff() {
        // The permission is checked before "finding": a denied phone never finds anything.
        XCTAssertEqual(summary(authorization: .denied, isFinding: true).value, "Off")
    }

    func testRestrictedWhileALookupIsStillRunningReadsRestricted() {
        XCTAssertEqual(summary(authorization: .restricted, isFinding: true).value, "Restricted")
    }

    func testNotAskedWhileALookupIsStillRunningReadsNotSet() {
        XCTAssertEqual(summary(authorization: .notDetermined, isFinding: true).value, "Not set")
    }

    func testAlwaysAllowedWithAKnownTownShowsTheTownAndTheInUseIcon() {
        XCTAssertEqual(
            summary(authorization: .authorizedAlways, currentTownName: "Dubai"),
            HomeLocationStatus.Summary(state: .usingCurrentLocation, title: "Location", value: "Dubai",
                                       symbolName: "location.fill", action: .changeLocation))
    }

    func testABlankTownNameWithNoLookupRunningFallsBackToCurrentLocation() {
        XCTAssertEqual(summary(authorization: .authorizedWhenInUse, currentTownName: "   ").value,
                       "Current location")
    }

    func testABlankTownNameWithALookupRunningIsStillFinding() {
        XCTAssertEqual(summary(authorization: .authorizedWhenInUse, currentTownName: "", isFinding: true).value,
                       "Finding…")
    }

    func testATownNameIsTrimmed() {
        XCTAssertEqual(summary(authorization: .authorizedWhenInUse, currentTownName: " Dubai ").value, "Dubai")
    }

    // MARK: VoiceOver

    func testTheSpokenDescriptionReadsTheTitleThenTheValue() {
        XCTAssertEqual(summary(authorization: .authorizedWhenInUse, currentTownName: "Dubai").spokenDescription,
                       "Location: Dubai")
        XCTAssertEqual(summary(homeName: "Paris", authorization: .authorizedWhenInUse).spokenDescription,
                       "Home: Paris")
    }
}
