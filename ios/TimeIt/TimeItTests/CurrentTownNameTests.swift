import XCTest
import CoreLocation
@testable import TimeIt

/// A geocoder the test steers: it records every call and answers with a
/// canned result, a failure, or — when `holdsAnswers` — only when the test
/// lets it (a slow geocoder).
final class FakePlaceNameLookup: PlaceNameLooking {
    private(set) var calls: [(latitude: Double, longitude: Double)] = []
    /// Lookups that have run to their end (answered or failed).
    private(set) var finishedCallCount = 0
    var answer: Result<String?, Error> = .success("Springfield")
    var holdsAnswers = false
    private var heldAnswers: [CheckedContinuation<Void, Never>] = []

    struct Failure: Error {}

    func townName(latitude: Double, longitude: Double) async throws -> String? {
        calls.append((latitude, longitude))
        defer { finishedCallCount += 1 }
        if holdsAnswers {
            await withCheckedContinuation { heldAnswers.append($0) }
        }
        return try answer.get()
    }

    func releaseHeldAnswers() {
        let held = heldAnswers
        heldAnswers = []
        held.forEach { $0.resume() }
    }
}

/// The town's name for the phone's position: the lookup rules.
@MainActor
final class CurrentTownNameResolverTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!
    private let lookup = FakePlaceNameLookup()

    override func setUp() {
        super.setUp()
        suiteName = "CurrentTownNameResolverTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func makeResolver(lookup: PlaceNameLooking? = nil) -> CurrentTownNameResolver {
        CurrentTownNameResolver(lookup: lookup ?? self.lookup, defaults: defaults)
    }

    func testASuccessfulLookupReturnsTheTownName() async {
        let name = await makeResolver().townName(latitude: 25.2048, longitude: 55.2708)
        XCTAssertEqual(name, "Springfield")
    }

    func testTheGeocoderIsAskedAboutTheRoundedPositionNotTheExactFix() async {
        _ = await makeResolver().townName(latitude: 25.20481, longitude: 55.27086)
        XCTAssertEqual(lookup.calls.count, 1)
        XCTAssertEqual(lookup.calls.first?.latitude, 25.20)
        XCTAssertEqual(lookup.calls.first?.longitude, 55.27)
    }

    func testAFailedLookupGivesNoNameAndIsNotRepeatedForThatPosition() async {
        lookup.answer = .failure(FakePlaceNameLookup.Failure())
        let resolver = makeResolver()

        let first = await resolver.townName(latitude: 25.2048, longitude: 55.2708)
        let second = await resolver.townName(latitude: 25.2049, longitude: 55.2709)

        XCTAssertNil(first)
        XCTAssertNil(second)
        XCTAssertEqual(lookup.calls.count, 1, "one lookup per rounded position, failed or not")
    }

    func testAnEmptyAnswerIsNotAName() async {
        lookup.answer = .success("   ")
        let resolver = makeResolver()

        let name = await resolver.townName(latitude: 25.2048, longitude: 55.2708)

        XCTAssertNil(name)
        XCTAssertNil(resolver.knownName(latitude: 25.2048, longitude: 55.2708))
    }

    func testTwoFixesInTheSameRoundedPositionMakeOneLookup() async {
        let resolver = makeResolver()

        _ = await resolver.townName(latitude: 25.2041, longitude: 55.2702)
        let second = await resolver.townName(latitude: 25.2049, longitude: 55.2709)

        XCTAssertEqual(second, "Springfield")
        XCTAssertEqual(lookup.calls.count, 1)
    }

    func testAFixInAnotherRoundedPositionMakesANewLookup() async {
        let resolver = makeResolver()

        _ = await resolver.townName(latitude: 25.2048, longitude: 55.2708)
        _ = await resolver.townName(latitude: 25.3048, longitude: 55.2708)

        XCTAssertEqual(lookup.calls.count, 2)
    }

    func testGoingBackToAnEarlierPositionInTheSameLaunchNeedsNoNewLookup() async {
        let resolver = makeResolver()
        _ = await resolver.townName(latitude: 25.2048, longitude: 55.2708)
        lookup.answer = .success("Shelbyville")
        _ = await resolver.townName(latitude: 25.3048, longitude: 55.2708)

        let back = await resolver.townName(latitude: 25.2048, longitude: 55.2708)

        XCTAssertEqual(back, "Springfield")
        XCTAssertEqual(lookup.calls.count, 2)
    }

    func testTheLastGoodNameIsShownAtOnceOnTheNextLaunch() async {
        _ = await makeResolver().townName(latitude: 25.2048, longitude: 55.2708)
        let nextLaunchLookup = FakePlaceNameLookup()
        let nextLaunch = makeResolver(lookup: nextLaunchLookup)

        XCTAssertEqual(nextLaunch.knownName(latitude: 25.2048, longitude: 55.2708), "Springfield",
                       "known with no lookup and no waiting")
        let name = await nextLaunch.townName(latitude: 25.2048, longitude: 55.2708)
        XCTAssertEqual(name, "Springfield")
        XCTAssertTrue(nextLaunchLookup.calls.isEmpty, "the saved name needs no new lookup")
    }

    func testASavedNameIsNotShownForADifferentPosition() async {
        _ = await makeResolver().townName(latitude: 25.2048, longitude: 55.2708)
        let nextLaunch = makeResolver(lookup: FakePlaceNameLookup())

        XCTAssertNil(nextLaunch.knownName(latitude: 40.7128, longitude: -74.0060),
                     "a town far away must never label this position")
    }

    func testASlowAnswerArrivesLaterAndOnlyOneLookupRuns() async {
        lookup.holdsAnswers = true
        let resolver = makeResolver()

        let slow = Task { await resolver.townName(latitude: 25.2048, longitude: 55.2708) }
        await Task.yield()
        XCTAssertNil(resolver.knownName(latitude: 25.2048, longitude: 55.2708), "nothing known while waiting")
        let whileWaiting = await resolver.townName(latitude: 25.2048, longitude: 55.2708)
        XCTAssertNil(whileWaiting, "a second ask while waiting gets nothing and starts no second lookup")

        lookup.releaseHeldAnswers()
        let arrived = await slow.value

        XCTAssertEqual(arrived, "Springfield")
        XCTAssertEqual(lookup.calls.count, 1)
        XCTAssertEqual(resolver.knownName(latitude: 25.2048, longitude: 55.2708), "Springfield")
    }

    func testEraseAllRemovesTheSavedNameAndTheNamesInMemory() async {
        let resolver = makeResolver()
        _ = await resolver.townName(latitude: 25.2048, longitude: 55.2708)
        XCTAssertNotNil(defaults.object(forKey: CurrentTownNameResolver.storageKey), "fixture: the name is saved")

        resolver.eraseAll()

        XCTAssertNil(defaults.object(forKey: CurrentTownNameResolver.storageKey))
        XCTAssertNil(resolver.knownName(latitude: 25.2048, longitude: 55.2708))
        XCTAssertNil(makeResolver().knownName(latitude: 25.2048, longitude: 55.2708), "nor on the next launch")
    }

    func testALookupRunningDuringTheEraseSavesNothingAfterIt() async {
        lookup.holdsAnswers = true
        let resolver = makeResolver()
        let slow = Task { await resolver.townName(latitude: 25.2048, longitude: 55.2708) }
        while lookup.calls.isEmpty { await Task.yield() }

        resolver.eraseAll()
        lookup.releaseHeldAnswers()
        let arrived = await slow.value

        XCTAssertNil(arrived, "the answer belonged to the erased data")
        XCTAssertNil(defaults.object(forKey: CurrentTownNameResolver.storageKey))
        XCTAssertNil(resolver.knownName(latitude: 25.2048, longitude: 55.2708))
    }

    func testAfterTheEraseTheSamePositionIsLookedUpAgain() async {
        let resolver = makeResolver()
        _ = await resolver.townName(latitude: 25.2048, longitude: 55.2708)

        resolver.eraseAll()
        let again = await resolver.townName(latitude: 25.2048, longitude: 55.2708)

        XCTAssertEqual(again, "Springfield")
        XCTAssertEqual(lookup.calls.count, 2)
    }
}

/// The geocoder's answer reduced to a town: never a street, region or country.
final class AppleReverseGeocoderTownTests: XCTestCase {

    func testTheTownIsTheLocality() {
        XCTAssertEqual(AppleReverseGeocoder.townName(locality: "Springfield", subAdministrativeArea: "Greene County"),
                       "Springfield")
    }

    func testWithNoLocalityTheCountyOrDistrictIsUsed() {
        XCTAssertEqual(AppleReverseGeocoder.townName(locality: nil, subAdministrativeArea: "Greene County"),
                       "Greene County")
        XCTAssertEqual(AppleReverseGeocoder.townName(locality: "  ", subAdministrativeArea: "Greene County"),
                       "Greene County")
    }

    func testWithNothingThereIsNoName() {
        XCTAssertNil(AppleReverseGeocoder.townName(locality: nil, subAdministrativeArea: nil))
        XCTAssertNil(AppleReverseGeocoder.townName(locality: "", subAdministrativeArea: " "))
    }

    func testTheNameIsTrimmed() {
        XCTAssertEqual(AppleReverseGeocoder.townName(locality: "  Dubai ", subAdministrativeArea: nil), "Dubai")
    }
}

/// What the main screen's top line reads while the phone's own position is in use.
@MainActor
final class DashboardTownNameTests: XCTestCase {

    /// One place the view model keeps its saved state: a settings suite and
    /// a forecast-cache file.
    private struct Storage {
        let suiteName: String
        let defaults: UserDefaults
        let cacheFile: URL
    }

    private var sharedStorage: Storage!
    private var allStorages: [Storage] = []
    private let dubai = CLLocation(latitude: 25.2048, longitude: 55.2708)

    override func setUp() {
        super.setUp()
        sharedStorage = makeStorage()
    }

    override func tearDown() {
        for storage in allStorages {
            storage.defaults.removePersistentDomain(forName: storage.suiteName)
            try? FileManager.default.removeItem(at: storage.cacheFile)
        }
        super.tearDown()
    }

    /// A fresh, empty settings suite and cache file, removed in tearDown.
    private func makeStorage() -> Storage {
        let suiteName = "DashboardTownNameTests-\(UUID().uuidString)"
        let storage = Storage(suiteName: suiteName,
                              defaults: UserDefaults(suiteName: suiteName)!,
                              cacheFile: FileManager.default.temporaryDirectory
                                  .appendingPathComponent("DashboardTownNameTests-\(UUID().uuidString).json"))
        allStorages.append(storage)
        return storage
    }

    private struct Rig {
        let viewModel: DashboardViewModel
        let api: EchoRatingService
        let preferences: PreferencesStore
        let lookup: FakePlaceNameLookup
        let resolver: CurrentTownNameResolver
    }

    private func makeRig(location: CLLocation? = nil,
                         lookup: FakePlaceNameLookup = FakePlaceNameLookup(),
                         home: SavedLocation? = nil,
                         storage: Storage? = nil,
                         withResolver: Bool = true) -> Rig {
        let storage = storage ?? sharedStorage!
        let defaults = storage.defaults
        let api = EchoRatingService()
        let preferences = PreferencesStore(defaults: defaults)
        preferences.homeLocation = home
        let resolver = CurrentTownNameResolver(lookup: lookup, defaults: defaults)
        let viewModel = DashboardViewModel(api: api,
                                           locationProvider: FakeLocationProvider(location: location ?? dubai),
                                           store: ActivityStore(defaults: defaults, seeds: Fixtures.liveSeeds),
                                           preferences: preferences,
                                           cache: ForecastCache(fileURL: storage.cacheFile),
                                           townNames: withResolver ? resolver : nil,
                                           deviceTimeZone: TimeZone(identifier: "Asia/Dubai")!)
        return Rig(viewModel: viewModel, api: api, preferences: preferences, lookup: lookup, resolver: resolver)
    }

    private func waitUntil(_ condition: @escaping @MainActor () -> Bool,
                           file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<200 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("condition never held", file: file, line: line)
    }

    func testThePhonesPositionShowsTheTownName() async {
        let rig = makeRig()

        await rig.viewModel.loadForecast()
        await waitUntil { rig.viewModel.activeLocationName == "Springfield" }

        XCTAssertEqual(rig.viewModel.activeLocationName, "Springfield")
    }

    func testAFailedLookupLeavesCurrentLocation() async {
        let lookup = FakePlaceNameLookup()
        lookup.answer = .failure(FakePlaceNameLookup.Failure())
        let rig = makeRig(lookup: lookup)

        await rig.viewModel.loadForecast()
        await waitUntil { lookup.finishedCallCount == 1 }
        for _ in 0..<20 { await Task.yield() }

        XCTAssertEqual(rig.viewModel.activeLocationName, "Current location",
                       "the lookup has finished and failed; nothing may replace the fallback")
    }

    func testASlowLookupShowsCurrentLocationFirstThenTheTown() async {
        let lookup = FakePlaceNameLookup()
        lookup.holdsAnswers = true
        let rig = makeRig(lookup: lookup)

        await rig.viewModel.loadForecast()
        await waitUntil { lookup.calls.count == 1 }
        XCTAssertEqual(rig.viewModel.activeLocationName, "Current location", "while the answer is pending")

        lookup.releaseHeldAnswers()
        await waitUntil { rig.viewModel.activeLocationName == "Springfield" }
    }

    func testReloadsDoNotLookTheSamePositionUpAgain() async {
        let rig = makeRig()
        await rig.viewModel.loadForecast()
        await waitUntil { rig.viewModel.activeLocationName == "Springfield" }

        await rig.viewModel.loadForecast()
        await rig.viewModel.refresh()

        XCTAssertEqual(rig.lookup.calls.count, 1)
    }

    func testTheSavedNameShowsOnTheNextLaunchBeforeAnyLookup() async {
        let first = makeRig()
        await first.viewModel.loadForecast()
        await waitUntil { first.viewModel.activeLocationName == "Springfield" }

        let secondLookup = FakePlaceNameLookup()
        secondLookup.holdsAnswers = true
        let second = makeRig(lookup: secondLookup)

        XCTAssertEqual(second.viewModel.activeLocationName, "Springfield",
                       "shown straight from the saved name, no lookup needed")
        XCTAssertTrue(secondLookup.calls.isEmpty)
    }

    func testAPickedCityKeepsItsOwnNameAndStartsNoLookup() async {
        let rig = makeRig(home: SavedLocation(name: "Ras Al Khaimah", lat: 25.79, lon: 55.94))

        await rig.viewModel.loadForecast()

        XCTAssertEqual(rig.viewModel.activeLocationName, "Ras Al Khaimah")
        XCTAssertTrue(rig.lookup.calls.isEmpty)
    }

    func testWithNoResolverTheHeaderStaysCurrentLocation() async {
        let rig = makeRig(withResolver: false)

        await rig.viewModel.loadForecast()

        XCTAssertEqual(rig.viewModel.activeLocationName, "Current location")
        XCTAssertTrue(rig.lookup.calls.isEmpty)
    }

    /// Only the label changes: the forecast request carries the same
    /// position and Activities, and the remembered last position stays
    /// nameless as before.
    func testTheForecastRequestAndTheRememberedPositionAreUnchanged() async {
        let withTown = makeRig(storage: makeStorage())
        await withTown.viewModel.loadForecast()
        await waitUntil { withTown.viewModel.activeLocationName == "Springfield" }
        let withoutTown = makeRig(storage: makeStorage(), withResolver: false)
        await withoutTown.viewModel.loadForecast()

        XCTAssertEqual(withTown.api.requests, withoutTown.api.requests,
                       "the same Activities go to the server, name or no name")
        XCTAssertEqual(withTown.preferences.lastResolvedLocation,
                       SavedLocation(name: "", lat: 25.2048, lon: 55.2708))
        XCTAssertEqual(withTown.preferences.lastResolvedLocation, withoutTown.preferences.lastResolvedLocation)
    }
}
