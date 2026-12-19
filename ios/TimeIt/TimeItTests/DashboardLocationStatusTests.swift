import Combine
import CoreLocation
import XCTest
@testable import TimeIt

/// The main screen's model keeps the shared `LocationStatus` up to date, so
/// the Location screen changes while it is open.
@MainActor
final class DashboardLocationStatusTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!
    private var cacheFile: URL!
    private let dubai = CLLocation(latitude: 25.2048, longitude: 55.2708)

    override func setUp() {
        super.setUp()
        suiteName = "DashboardLocationStatusTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        cacheFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("DashboardLocationStatusTests-\(UUID().uuidString).json")
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: cacheFile)
        super.tearDown()
    }

    private struct Rig {
        let viewModel: DashboardViewModel
        let provider: FakeLocationProvider
        let lookup: FakePlaceNameLookup
        let preferences: PreferencesStore
    }

    private func makeRig(location: CLLocation? = nil,
                         authorization: CLAuthorizationStatus = .authorizedWhenInUse,
                         lookup: FakePlaceNameLookup = FakePlaceNameLookup(),
                         home: SavedLocation? = nil) -> Rig {
        let provider = FakeLocationProvider(location: location, authorization: authorization)
        let preferences = PreferencesStore(defaults: defaults)
        preferences.homeLocation = home
        let viewModel = DashboardViewModel(api: EchoRatingService(),
                                           locationProvider: provider,
                                           store: ActivityStore(defaults: defaults, seeds: Fixtures.liveSeeds),
                                           preferences: preferences,
                                           cache: ForecastCache(fileURL: cacheFile),
                                           townNames: CurrentTownNameResolver(lookup: lookup, defaults: defaults),
                                           deviceTimeZone: TimeZone(identifier: "Asia/Dubai")!)
        return Rig(viewModel: viewModel, provider: provider, lookup: lookup, preferences: preferences)
    }

    private func waitUntil(_ condition: @escaping @MainActor () -> Bool,
                           file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<200 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("condition never held", file: file, line: line)
    }

    func testAllowedWithNoFixYetIsFinding() {
        let rig = makeRig(location: nil, authorization: .authorizedWhenInUse)

        XCTAssertTrue(rig.viewModel.locationStatus.isFindingCurrentLocation)
        XCTAssertNil(rig.viewModel.locationStatus.currentTownName)
    }

    func testTheStatusCarriesThePermissionOfTheProvider() {
        XCTAssertEqual(makeRig(authorization: .denied).viewModel.locationStatus.authorization, .denied)
        XCTAssertEqual(makeRig(authorization: .restricted).viewModel.locationStatus.authorization, .restricted)
    }

    func testAPermissionChangeReachesTheStatusWhileTheScreenIsOpen() async {
        let rig = makeRig(authorization: .denied)

        rig.provider.authorizationStatus = .authorizedWhenInUse

        await waitUntil { rig.viewModel.locationStatus.authorization == .authorizedWhenInUse }
    }

    func testASlowTownLookupIsFindingThenTheTownIsKnown() async {
        let lookup = FakePlaceNameLookup()
        lookup.holdsAnswers = true
        let rig = makeRig(location: dubai, lookup: lookup)
        await waitUntil { lookup.calls.count == 1 }
        XCTAssertTrue(rig.viewModel.locationStatus.isFindingCurrentLocation, "the lookup is running")
        XCTAssertNil(rig.viewModel.locationStatus.currentTownName)

        lookup.releaseHeldAnswers()

        await waitUntil { rig.viewModel.locationStatus.currentTownName == "Springfield" }
        XCTAssertFalse(rig.viewModel.locationStatus.isFindingCurrentLocation)
    }

    func testAFailedTownLookupStopsFindingAndLeavesNoName() async {
        let lookup = FakePlaceNameLookup()
        lookup.answer = .failure(FakePlaceNameLookup.Failure())
        let rig = makeRig(location: dubai, lookup: lookup)

        await waitUntil { lookup.finishedCallCount == 1 }
        await waitUntil { !rig.viewModel.locationStatus.isFindingCurrentLocation }

        XCTAssertNil(rig.viewModel.locationStatus.currentTownName)
        XCTAssertEqual(rig.viewModel.locationStatus.summary(homeName: nil).value, "Current location")
    }

    func testAFailedFixStopsFinding() async {
        let rig = makeRig(location: nil, authorization: .authorizedWhenInUse)
        XCTAssertTrue(rig.viewModel.locationStatus.isFindingCurrentLocation)

        rig.provider.failFix()

        await waitUntil { !rig.viewModel.locationStatus.isFindingCurrentLocation }
    }

    func testTheTownNameIsKnownStraightAwayWhenAnEarlierLaunchSavedIt() async {
        let first = makeRig(location: dubai)
        await waitUntil { first.viewModel.locationStatus.currentTownName == "Springfield" }

        let second = makeRig(location: dubai, lookup: FakePlaceNameLookup())

        XCTAssertEqual(second.viewModel.locationStatus.currentTownName, "Springfield")
        XCTAssertFalse(second.viewModel.locationStatus.isFindingCurrentLocation)
    }

    func testAPickedCityGivesNoCurrentTownName() {
        let rig = makeRig(location: dubai, home: SavedLocation(name: "Paris", lat: 48.86, lon: 2.35))

        XCTAssertNil(rig.viewModel.locationStatus.currentTownName)
        XCTAssertEqual(rig.viewModel.locationStatus.summary(homeName: rig.preferences.homeLocation?.name).value,
                       "Paris")
    }

    func testClearingThePickedCityBringsTheTownBack() async {
        let rig = makeRig(location: dubai, home: SavedLocation(name: "Paris", lat: 48.86, lon: 2.35))

        rig.preferences.homeLocation = nil

        await waitUntil { rig.viewModel.locationStatus.currentTownName == "Springfield" }
    }

    func testClearingAPickedCityNeverFlashesCurrentLocationBeforeTheTown() async {
        let lookup = FakePlaceNameLookup()
        lookup.holdsAnswers = true
        let rig = makeRig(location: dubai, lookup: lookup, home: SavedLocation(name: "Paris", lat: 48.86, lon: 2.35))

        rig.preferences.homeLocation = nil

        // Read at once, as the open screen does in the same frame the home clears.
        XCTAssertEqual(rig.viewModel.locationStatus.summary(homeName: nil).value, "Finding…")
        await waitUntil { lookup.calls.count == 1 }
        XCTAssertEqual(rig.viewModel.locationStatus.summary(homeName: nil).value, "Finding…")
        lookup.releaseHeldAnswers()
        await waitUntil { rig.viewModel.locationStatus.summary(homeName: nil).value == "Springfield" }
    }

    func testWithNoTownLookupAtAllTheCurrentLocationIsNotFinding() {
        let provider = FakeLocationProvider(location: dubai, authorization: .authorizedWhenInUse)
        let viewModel = DashboardViewModel(api: EchoRatingService(), locationProvider: provider,
                                           store: ActivityStore(defaults: defaults, seeds: Fixtures.liveSeeds),
                                           preferences: PreferencesStore(defaults: defaults),
                                           cache: ForecastCache(fileURL: cacheFile),
                                           townNames: nil,
                                           deviceTimeZone: TimeZone(identifier: "Asia/Dubai")!)

        XCTAssertEqual(viewModel.locationStatus.summary(homeName: nil).value, "Current location")
    }

    func testAMoveToANewTownAfterAnEndedLookupIsFindingUntilTheNewTownAnswers() async {
        let lookup = FakePlaceNameLookup()
        lookup.answer = .failure(FakePlaceNameLookup.Failure())
        let rig = makeRig(location: dubai, lookup: lookup)
        await waitUntil { lookup.finishedCallCount == 1 }
        await waitUntil { !rig.viewModel.locationStatus.isFindingCurrentLocation }

        // About 110 km away: a new rounded position, so a second lookup runs.
        lookup.answer = .success("Springfield")
        lookup.holdsAnswers = true
        rig.provider.location = CLLocation(latitude: 24.45, longitude: 54.38)

        await waitUntil { lookup.calls.count == 2 }
        XCTAssertTrue(rig.viewModel.locationStatus.isFindingCurrentLocation, "the new town's lookup is running")
        XCTAssertEqual(rig.viewModel.locationStatus.summary(homeName: nil).value, "Finding…")

        lookup.releaseHeldAnswers()
        await waitUntil { rig.viewModel.locationStatus.summary(homeName: nil).value == "Springfield" }
    }

    func testASmallMoveAfterAFailedLookupStaysCurrentLocationNotFinding() async {
        let lookup = FakePlaceNameLookup()
        lookup.answer = .failure(FakePlaceNameLookup.Failure())
        let rig = makeRig(location: dubai, lookup: lookup)
        await waitUntil { lookup.finishedCallCount == 1 }
        await waitUntil { !rig.viewModel.locationStatus.isFindingCurrentLocation }

        // Every new position of a phone differs a little from the last.
        rig.provider.location = CLLocation(latitude: dubai.coordinate.latitude + 0.0001,
                                           longitude: dubai.coordinate.longitude + 0.0001)

        XCTAssertFalse(rig.viewModel.locationStatus.isFindingCurrentLocation)
        XCTAssertEqual(rig.viewModel.locationStatus.summary(homeName: nil).value, "Current location")
    }
}
