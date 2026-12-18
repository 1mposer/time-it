import Combine
import CoreLocation
import XCTest
@testable import TimeIt

/// The one place that answers "where does this app think I am?" for the
/// Location screen, Settings' Home row and the city search.
@MainActor
final class LocationStatusTests: XCTestCase {

    func testAPickedCityIsTheHomeWhateverElseIsKnown() {
        let status = LocationStatus()
        status.update(authorization: .authorizedWhenInUse, currentTownName: "Dubai", isFindingCurrentLocation: false)

        XCTAssertEqual(
            status.summary(homeName: "Paris"),
            HomeLocationStatus.Summary(state: .homeSet, title: "Home", value: "Paris",
                                       symbolName: "house", action: .changeLocation))
    }

    func testTheKnownTownIsShownWhileTheCurrentLocationIsInUse() {
        let status = LocationStatus()
        status.update(authorization: .authorizedWhenInUse, currentTownName: "Dubai", isFindingCurrentLocation: false)

        XCTAssertEqual(status.summary(homeName: nil).value, "Dubai")
    }

    func testFindingIsShownWhileTheTownIsBeingFound() {
        let status = LocationStatus()
        status.update(authorization: .authorizedWhenInUse, currentTownName: nil, isFindingCurrentLocation: true)

        XCTAssertEqual(status.summary(homeName: nil).value, "Finding…")
    }

    func testADeniedPermissionReadsOffEvenWithAnOldTownName() {
        let status = LocationStatus()
        status.update(authorization: .denied, currentTownName: "Dubai", isFindingCurrentLocation: false)

        XCTAssertEqual(status.summary(homeName: nil).value, "Off")
    }

    func testTheSummaryFollowsAnUpdateWhileTheScreenIsOpen() {
        let status = LocationStatus()
        status.update(authorization: .denied, currentTownName: nil, isFindingCurrentLocation: false)
        XCTAssertEqual(status.summary(homeName: nil).value, "Off")

        status.update(authorization: .authorizedWhenInUse, currentTownName: "Dubai", isFindingCurrentLocation: false)

        XCTAssertEqual(status.summary(homeName: nil).value, "Dubai")
    }

    func testAnUpdateThatChangesNothingTellsNoOne() {
        let status = LocationStatus()
        var announcements = 0
        let subscription = status.objectWillChange.sink { announcements += 1 }

        status.update(authorization: .authorizedWhenInUse, currentTownName: "Dubai", isFindingCurrentLocation: false)
        status.update(authorization: .authorizedWhenInUse, currentTownName: "Dubai", isFindingCurrentLocation: false)

        XCTAssertEqual(announcements, 1, "only the first update changed anything")
        subscription.cancel()
    }

    func testTheNeverDropRuleReadsThePermission() {
        let status = LocationStatus()
        status.update(authorization: .denied, currentTownName: nil, isFindingCurrentLocation: false)
        XCTAssertFalse(status.canUseCurrentLocation)

        status.update(authorization: .authorizedAlways, currentTownName: nil, isFindingCurrentLocation: false)
        XCTAssertTrue(status.canUseCurrentLocation)
    }
}

/// When the Location screen says "Finding…" rather than "Current location".
final class FindingCurrentLocationRuleTests: XCTestCase {

    private func isFinding(hasFix: Bool = false, locationFailed: Bool = false,
                           townIsKnown: Bool = false, townLookupIsRunning: Bool = false) -> Bool {
        HomeLocationStatus.isFindingCurrentLocation(hasFix: hasFix, locationFailed: locationFailed,
                                                    townIsKnown: townIsKnown,
                                                    townLookupIsRunning: townLookupIsRunning)
    }

    func testWaitingForAFixIsFinding() {
        XCTAssertTrue(isFinding(hasFix: false))
    }

    func testAFixWithNoTownAndALookupRunningIsFinding() {
        XCTAssertTrue(isFinding(hasFix: true, townLookupIsRunning: true))
    }

    func testAFixWithNoTownAndNoLookupRunningIsNotFinding() {
        // The lookup failed or the place has no town: stop saying "Finding…".
        XCTAssertFalse(isFinding(hasFix: true, townLookupIsRunning: false))
    }

    func testAFailedFixIsNotFinding() {
        XCTAssertFalse(isFinding(hasFix: false, locationFailed: true))
    }

    func testAKnownTownIsNeverFinding() {
        XCTAssertFalse(isFinding(hasFix: false, townIsKnown: true))
        XCTAssertFalse(isFinding(hasFix: true, townIsKnown: true, townLookupIsRunning: true))
    }
}
