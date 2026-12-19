import CoreLocation
import XCTest
@testable import TimeIt

/// Fresh-eyes note 8: "Use current location" can't wipe a picked city while
/// location is off. (What the Home row and the Location screen say is pinned
/// by `LocationSummaryTests`.)
final class HomeLocationStatusTests: XCTestCase {

    func testUseCurrentLocationIsOfferedOnlyWhenLocationCanBeUsed() {
        XCTAssertFalse(HomeLocationStatus.canUseCurrentLocation(authorization: .denied))
        XCTAssertFalse(HomeLocationStatus.canUseCurrentLocation(authorization: .restricted))
        XCTAssertTrue(HomeLocationStatus.canUseCurrentLocation(authorization: .authorizedWhenInUse))
        XCTAssertTrue(HomeLocationStatus.canUseCurrentLocation(authorization: .notDetermined))
    }
}
