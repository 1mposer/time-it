import XCTest
import Combine
import CoreLocation
@testable import TimeIt

// MARK: - Fakes

final class FakeRatingService: RatingFetching {
    var result: Result<ForecastResponse, Error>
    var onFetch: (@MainActor () -> Void)?
    private(set) var capturedLat: Double?
    private(set) var capturedLon: Double?
    private(set) var capturedActivities: [ActivityInput]?
    private(set) var fetchCount = 0

    init(result: Result<ForecastResponse, Error>) {
        self.result = result
    }

    func fetchRatings(lat: Double, lon: Double, activities: [ActivityInput]) async throws -> ForecastResponse {
        capturedLat = lat
        capturedLon = lon
        capturedActivities = activities
        fetchCount += 1
        if let onFetch {
            await MainActor.run { onFetch() }
        }
        let forecast = try result.get()
        // Like the real server, answer with one result per requested Activity,
        // in request order. A forecast a test built with its own Activities is
        // returned untouched, so tests can still inject a specific reply.
        guard forecast.activities.isEmpty else { return forecast }
        let echoedActivities = activities.map { requested in
            Fixtures.makeActivity(id: requested.id,
                                  label: requested.label,
                                  days: [Fixtures.makeDay(dayIndex: 0)])
        }
        return ForecastResponse(forecastStart: forecast.forecastStart,
                                timezone: forecast.timezone,
                                activities: echoedActivities,
                                hours: forecast.hours)
    }
}

@MainActor
final class FakeLocationProvider: LocationProviding {
    private let subject: CurrentValueSubject<CLLocation?, Never>
    private let authSubject: CurrentValueSubject<CLAuthorizationStatus, Never>

    /// Setting this publishes, like the real manager's @Published property.
    var location: CLLocation? {
        get { subject.value }
        set { subject.send(newValue) }
    }

    var locationPublisher: AnyPublisher<CLLocation?, Never> {
        subject.eraseToAnyPublisher()
    }

    /// Setting this publishes, like the real manager's @Published property.
    var authorizationStatus: CLAuthorizationStatus {
        get { authSubject.value }
        set { authSubject.send(newValue) }
    }

    var authorizationPublisher: AnyPublisher<CLAuthorizationStatus, Never> {
        authSubject.eraseToAnyPublisher()
    }

    private let failureSubject = PassthroughSubject<Void, Never>()

    var locationFailurePublisher: AnyPublisher<Void, Never> {
        failureSubject.eraseToAnyPublisher()
    }

    /// A requested fix failed (what the real manager publishes from
    /// `didFailWithError`, a denial excluded).
    func failFix() {
        failureSubject.send()
    }

    private(set) var requestLocationCalled = false
    private(set) var requestLocationCount = 0
    private(set) var requestAuthorizationCalled = false
    /// When set, `requestLocation()` answers with this fix on a later
    /// main-actor hop — the real manager's asynchronous delivery. Nil = a
    /// request is recorded but never answered (a fix still pending).
    var fixOnRequest: CLLocation?

    init(location: CLLocation? = nil, authorization: CLAuthorizationStatus = .notDetermined) {
        subject = CurrentValueSubject(location)
        authSubject = CurrentValueSubject(authorization)
    }

    func requestLocation() {
        requestLocationCalled = true
        requestLocationCount += 1
        if let fix = fixOnRequest {
            Task { @MainActor in self.location = fix }
        }
    }

    func requestAuthorization() {
        requestAuthorizationCalled = true
    }
}

// MARK: - Tests

@MainActor
final class DashboardViewModelTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "DashboardViewModelTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    /// Default: a real fix + live seeds, so most tests just need a POST to
    /// happen. Chain tests pass `location: nil`; dormancy tests pass seeds.
    private func makeVM(result: Result<ForecastResponse, Error>,
                        location: CLLocation? = CLLocation(latitude: 25.2048, longitude: 55.2708),
                        authorization: CLAuthorizationStatus = .notDetermined,
                        seeds: [AuthoredActivity] = Fixtures.liveSeeds,
                        home: SavedLocation? = nil,
                        deviceTimeZone: TimeZone = TimeZone(identifier: "Asia/Dubai")!,
                        locationRetryWait: @escaping () async -> Void = {})
        -> (DashboardViewModel, FakeRatingService, FakeLocationProvider, ActivityStore, PreferencesStore) {
        let api = FakeRatingService(result: result)
        let locationProvider = FakeLocationProvider(location: location, authorization: authorization)
        let preferences = PreferencesStore(defaults: defaults)
        // Applied BEFORE the VM exists: set afterwards, the homeLocation sink
        // spawns a background reload whose generation bump cancels the test's
        // own awaited load — the assertion then reads stale state.
        if let home { preferences.homeLocation = home }
        let store = ActivityStore(defaults: defaults, seeds: seeds)
        let vm = DashboardViewModel(api: api, locationProvider: locationProvider,
                                    store: store, preferences: preferences,
                                    deviceTimeZone: deviceTimeZone,
                                    locationRetryWait: locationRetryWait)
        return (vm, api, locationProvider, store, preferences)
    }

    // MARK: no-location placeholders (note 13)

    func testNoLocationPlaceholdersAreOnePerActivityWithItsName() {
        let (vm, _, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                      location: nil, seeds: [Fixtures.liveSeeds[0]])
        XCTAssertEqual(vm.noLocationPlaceholders.map(\.id), ["cycling"],
                       "one activity → one placeholder, not a fixed two")
        XCTAssertEqual(vm.noLocationPlaceholders.map(\.label), ["Cycling"])
    }

    func testNoLocationPlaceholdersFollowTheStoreOrderIncludingDormant() {
        let dormant = AuthoredActivity(id: "dormant-one", label: "Stars", iconSymbol: "moon.stars.fill",
                                       templateOrigin: nil, displayMetrics: ["cloudCover"],
                                       thresholds: ["cloudCover": Threshold(max: 40, required: true)],
                                       window: nil)
        let (vm, _, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                      location: nil, seeds: Fixtures.liveSeeds + [dormant])
        XCTAssertEqual(vm.noLocationPlaceholders.map(\.label), ["Cycling", "Fishing Lite", "Stars"])
    }

    // MARK: loadForecast

    func testLoadForecastSuccessSetsForecast() async throws {
        let forecast = Fixtures.makeForecast(activities: [Fixtures.makeActivity(days: [Fixtures.makeDay(dayIndex: 0)])])
        let (vm, api, _, _, _) = makeVM(result: .success(forecast))
        api.onFetch = { [weak vm] in
            XCTAssertEqual(vm?.isLoading, true, "isLoading must be true while the request is in flight")
        }

        await vm.loadForecast()

        XCTAssertEqual(vm.forecast?.timezone, "Asia/Dubai")
        XCTAssertNil(vm.errorMessage)
        XCTAssertFalse(vm.isLoading)
    }

    func testProviderUnavailableMapsToTransientMessage() async {
        let (vm, _, _, _, _) = makeVM(result: .failure(APIError.providerUnavailable))

        await vm.loadForecast()

        XCTAssertNil(vm.forecast)
        XCTAssertFalse(vm.isLoading)
        XCTAssertEqual(vm.errorMessage, APIError.providerUnavailable.userMessage)
        XCTAssertTrue(vm.isTransientError, "a 502 is transient — the UI should suggest retrying")
    }

    func testA500OnFirstLoadShowsTheTransientState() async {
        let (vm, _, _, _, _) = makeVM(result: .failure(APIError.serverError(statusCode: 500)))

        await vm.loadForecast()

        XCTAssertNil(vm.forecast)
        XCTAssertEqual(vm.errorMessage, APIError.serverError(statusCode: 500).userMessage)
        XCTAssertTrue(vm.isTransientError, "a 500 is worth a retry — the same Try Again state as a 502")
        XCTAssertNotEqual(APIError.serverError(statusCode: 500).userMessage,
                          APIError.providerUnavailable.userMessage,
                          "502 and 500 must surface differently")
    }

    func testValidationRejectionSurfacesOffendingActivity() async {
        let error = APIError.validationRejected(message: "\"Stargazing\" was rejected by the server: min greater than max")
        let (vm, _, _, _, _) = makeVM(result: .failure(error))

        await vm.loadForecast()

        XCTAssertEqual(vm.errorMessage, error.userMessage)
        XCTAssertTrue(vm.errorMessage?.contains("Stargazing") == true,
                      "the 400 backstop names the offending Activity (#5b §7)")
        XCTAssertFalse(vm.isTransientError)
    }

    func testConnectionFailureSetsErrorMessage() async {
        let (vm, _, _, _, _) = makeVM(result: .failure(URLError(.cannotConnectToHost)))

        await vm.loadForecast()

        XCTAssertNil(vm.forecast)
        XCTAssertEqual(vm.errorMessage, "Can't reach Time it right now. Check your connection and try again.")
        XCTAssertFalse(vm.isLoading)
    }

    // MARK: location resolution — home → GPS → lastResolved → none

    func testNoLocationAnywhereSkipsPostAndRaisesSignal() async {
        let forecast = Fixtures.makeForecast(activities: [])
        let (vm, api, locationProvider, _, _) = makeVM(result: .success(forecast), location: nil)

        await vm.loadForecast()

        XCTAssertFalse(locationProvider.requestLocationCalled,
                       "not authorized → no fix request from a load")
        XCTAssertFalse(locationProvider.requestAuthorizationCalled,
                       "a load must NEVER fire the permission prompt — the first-launch hook and the CTA own it (issue #16)")
        XCTAssertEqual(api.fetchCount, 0, "the Dubai fallback is deleted — a nil chain never POSTs coordinates")
        XCTAssertNil(vm.forecast)
        XCTAssertTrue(vm.hasNoLocation)
        XCTAssertNil(vm.activeLocationName)
        XCTAssertFalse(vm.isLoading)
    }

    // MARK: "Enable location" CTA routing

    func testLoadWarmsAFixOnlyWhenAuthorized() async {
        let forecast = Fixtures.makeForecast(activities: [])
        let (vm, _, locationProvider, _, _) = makeVM(result: .success(forecast),
                                                     authorization: .authorizedWhenInUse)

        await vm.loadForecast()

        XCTAssertTrue(locationProvider.requestLocationCalled, "authorized loads still warm a fresh fix")
        XCTAssertFalse(locationProvider.requestAuthorizationCalled)
    }

    func testEnableCTAFiresThePromptWhenNotYetAsked() {
        let (vm, _, locationProvider, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                                     location: nil)

        vm.requestLocationAccess()

        XCTAssertTrue(locationProvider.requestAuthorizationCalled, "not-determined → the system prompt")
        XCTAssertFalse(locationProvider.requestLocationCalled, "no premature fix request before the grant")
    }

    func testEnableCTAWarmsAFixWhenAlreadyAuthorized() {
        let (vm, _, locationProvider, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                                     location: nil,
                                                     authorization: .authorizedWhenInUse)

        vm.requestLocationAccess()

        XCTAssertTrue(locationProvider.requestLocationCalled, "authorized-but-fixless just needs a fix")
        XCTAssertFalse(locationProvider.requestAuthorizationCalled, "the prompt is a no-op here — don't ask")
    }

    func testDeniedAndRestrictedAreDistinctRoutes() {
        let (deniedVM, _, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                            location: nil, authorization: .denied)
        XCTAssertTrue(deniedVM.locationPermissionDenied, "denied → the view deep-links to system Settings")
        XCTAssertFalse(deniedVM.locationPermissionRestricted)

        let (restrictedVM, _, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                                location: nil, authorization: .restricted)
        XCTAssertTrue(restrictedVM.locationPermissionRestricted,
                      "restricted (MDM/parental) → honest copy, not a dead-end Settings link (audit F5)")
        XCTAssertFalse(restrictedVM.locationPermissionDenied)
    }

    // MARK: first-launch permission prompt (issue #16 — reverses audit F1 for the cold start)

    func testInitialPromptFiresWhenNeverAskedAndNoHome() {
        let (vm, _, locationProvider, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                                     location: nil)

        vm.requestInitialLocationPermissionIfNeeded()

        XCTAssertTrue(locationProvider.requestAuthorizationCalled,
                      "fresh install → prompt immediately; a new user defaults to where they are (issue #16)")
    }

    func testInitialPromptSkippedWhenHomeIsSet() {
        let (vm, _, locationProvider, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                                     location: nil,
                                                     home: SavedLocation(name: "Bangkok", lat: 13.7563, lon: 100.5018))

        vm.requestInitialLocationPermissionIfNeeded()

        XCTAssertFalse(locationProvider.requestAuthorizationCalled,
                       "a chosen home already answers the location question — don't prompt over it")
    }

    func testInitialPromptSkippedWhenDenied() {
        let (vm, _, locationProvider, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                                     location: nil, authorization: .denied)

        vm.requestInitialLocationPermissionIfNeeded()

        XCTAssertFalse(locationProvider.requestAuthorizationCalled,
                       "denied → the system prompt can't re-fire; the CTA's Settings deep-link owns this route")
    }

    func testInitialPromptSkippedWhenAlreadyAuthorized() {
        let (vm, _, locationProvider, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                                     location: nil, authorization: .authorizedWhenInUse)

        vm.requestInitialLocationPermissionIfNeeded()

        XCTAssertFalse(locationProvider.requestAuthorizationCalled,
                       "already granted → nothing to ask; loads warm the fix themselves")
    }

    // MARK: timezone-mismatch warning — home on a different wall clock

    func testHomeInDifferentZonePublishesTimezoneWarning() async {
        let (vm, _, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                      home: SavedLocation(name: "Dubai", lat: 25.2048, lon: 55.2708),
                                      deviceTimeZone: TimeZone(identifier: "Asia/Bangkok")!)

        await vm.loadForecast()

        XCTAssertEqual(vm.timezoneWarning,
                       "Dubai is 3 hours behind your device. Dashboard times, including the clock, follow Dubai time.")
    }

    func testGPSLocationNeverWarnsAboutTimezone() async {
        let (vm, _, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                      deviceTimeZone: TimeZone(identifier: "Asia/Bangkok")!)

        await vm.loadForecast()

        XCTAssertNil(vm.timezoneWarning,
                     "only a chosen home warns — the GPS path follows the device itself")
    }

    func testAcknowledgedWarningStaysQuietAcrossRelaunch() async {
        let bangkokDevice = TimeZone(identifier: "Asia/Bangkok")!
        let (vm, _, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                      home: SavedLocation(name: "Dubai", lat: 25.2048, lon: 55.2708),
                                      deviceTimeZone: bangkokDevice)
        await vm.loadForecast()
        XCTAssertNotNil(vm.timezoneWarning)

        vm.acknowledgeTimezoneWarning()
        XCTAssertNil(vm.timezoneWarning, "OK dismisses the alert")

        let (relaunchedVM, _, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                                deviceTimeZone: bangkokDevice)
        await relaunchedVM.loadForecast()
        XCTAssertNil(relaunchedVM.timezoneWarning,
                     "the acknowledgement persists — warned once per chosen home, not per fetch")
    }

    func testDifferentHomeWarnsAgainAfterAcknowledgement() async {
        let bangkokDevice = TimeZone(identifier: "Asia/Bangkok")!
        let (vm, _, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                      home: SavedLocation(name: "Dubai", lat: 25.2048, lon: 55.2708),
                                      deviceTimeZone: bangkokDevice)
        await vm.loadForecast()
        vm.acknowledgeTimezoneWarning()

        let (movedVM, _, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                           home: SavedLocation(name: "Abu Dhabi", lat: 24.4539, lon: 54.3773),
                                           deviceTimeZone: bangkokDevice)
        await movedVM.loadForecast()

        XCTAssertEqual(movedVM.timezoneWarning,
                       "Abu Dhabi is 3 hours behind your device. Dashboard times, including the clock, follow Abu Dhabi time.",
                       "the acknowledgement is per home — a newly chosen city warns afresh")
    }

    func testUsesDeviceLocationWhenAvailable() async {
        let forecast = Fixtures.makeForecast(activities: [])
        let (vm, api, _, _, _) = makeVM(result: .success(forecast),
                                        location: CLLocation(latitude: 24.4539, longitude: 54.3773))

        await vm.loadForecast()

        XCTAssertEqual(api.capturedLat, 24.4539)
        XCTAssertEqual(api.capturedLon, 54.3773)
    }

    func testHomeLocationWinsOverGPS() async {
        PreferencesStore(defaults: defaults).homeLocation = SavedLocation(name: "Ras Al Khaimah", lat: 25.8007, lon: 55.9762)
        let forecast = Fixtures.makeForecast(activities: [])
        let (vm, api, _, _, _) = makeVM(result: .success(forecast),
                                        location: CLLocation(latitude: 24.4539, longitude: 54.3773))

        await vm.loadForecast()

        XCTAssertEqual(api.capturedLat, 25.8007)
        XCTAssertEqual(api.capturedLon, 55.9762)
        XCTAssertEqual(vm.activeLocationName, "Ras Al Khaimah", "the picked city names the header")
    }

    func testGpsWinsOverLastResolvedCache() async {
        let forecast = Fixtures.makeForecast(activities: [])
        let (vm, api, _, _, preferences) = makeVM(result: .success(forecast),
                                                  location: CLLocation(latitude: 24.4539, longitude: 54.3773))
        preferences.lastResolvedLocation = SavedLocation(name: "Cached", lat: 10, lon: 10)

        await vm.loadForecast()

        XCTAssertEqual(api.capturedLat, 24.4539, "a live fix beats the cache")
        XCTAssertEqual(vm.activeLocationName, "Current location")
    }

    func testLastResolvedCacheFeedsTheFetchWhenHomeAndGpsAbsent() async {
        let forecast = Fixtures.makeForecast(activities: [])
        let (vm, api, _, _, preferences) = makeVM(result: .success(forecast), location: nil)
        preferences.lastResolvedLocation = SavedLocation(name: "Toronto", lat: 43.6532, lon: -79.3832)

        await vm.loadForecast()

        XCTAssertEqual(api.capturedLat, 43.6532)
        XCTAssertEqual(api.capturedLon, -79.3832)
        XCTAssertFalse(vm.hasNoLocation)
        XCTAssertEqual(vm.activeLocationName, "Toronto", "the cached name labels the header")
    }

    // MARK: lastResolved persistence — write on success only

    func testSuccessfulFetchPersistsTheResolvedLocation() async {
        PreferencesStore(defaults: defaults).homeLocation = SavedLocation(name: "Ras Al Khaimah", lat: 25.8007, lon: 55.9762)
        let forecast = Fixtures.makeForecast(activities: [])
        let (vm, _, _, _, preferences) = makeVM(result: .success(forecast))

        await vm.loadForecast()

        XCTAssertEqual(preferences.lastResolvedLocation,
                       SavedLocation(name: "Ras Al Khaimah", lat: 25.8007, lon: 55.9762))
        XCTAssertEqual(PreferencesStore(defaults: defaults).lastResolvedLocation?.name, "Ras Al Khaimah",
                       "persisted to defaults, not just in-memory")
    }

    func testGpsFetchPersistsCoordinatesWithNoFabricatedName() async {
        let forecast = Fixtures.makeForecast(activities: [])
        let (vm, _, _, _, preferences) = makeVM(result: .success(forecast),
                                                location: CLLocation(latitude: 24.4539, longitude: 54.3773))

        await vm.loadForecast()

        XCTAssertEqual(preferences.lastResolvedLocation?.lat, 24.4539)
        XCTAssertEqual(preferences.lastResolvedLocation?.lon, 54.3773)
        XCTAssertEqual(preferences.lastResolvedLocation?.name, "", "a GPS fix has no place name — none is invented")
    }

    func testFailedFetchDoesNotPersistLastResolved() async {
        let (vm, _, _, _, preferences) = makeVM(result: .failure(APIError.providerUnavailable))

        await vm.loadForecast()

        XCTAssertNil(preferences.lastResolvedLocation, "only a successful rating proves the location works")
    }

    // MARK: activities come from the store

    func testPostsTheLiveStoreActivitiesInOrder() async {
        let (vm, api, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])))

        await vm.loadForecast()

        XCTAssertEqual(api.capturedActivities?.map(\.id), ["cycling", "fishing-lite"],
                       "live activities POST in store order (= card order)")
    }

    // MARK: dormancy — window == nil never reaches any request

    func testDormantActivityIsExcludedFromThePostBody() async {
        let (vm, api, _, store, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])), seeds: [])
        store.add(AuthoredActivity(id: "live", label: "Padel", iconSymbol: "questionmark.circle",
                                   templateOrigin: nil,
                                   displayMetrics: ["temp"],
                                   thresholds: ["temp": Threshold(min: 15, max: 35, required: true)],
                                   window: WindowSpec(startHour: 6, endHour: 10)))
        store.add(AuthoredActivity(id: "dormant", label: "Stargazing", iconSymbol: "moon.stars.fill",
                                   templateOrigin: nil,
                                   displayMetrics: ["cloudCover"],
                                   thresholds: ["cloudCover": Threshold(max: 20, required: true)],
                                   window: nil))

        await vm.loadForecast()

        XCTAssertEqual(api.capturedActivities?.map(\.id), ["live"],
                       "a dormant Activity is stored and visible but can never rate — it must not reach the server window-less")
    }

    func testAllDormantStoreMakesNoRequestAtAll() async {
        let dormantSeeds = Fixtures.liveSeeds.map { seed -> AuthoredActivity in
            var copy = seed
            copy.window = nil
            return copy
        }
        let (vm, api, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                        seeds: dormantSeeds)

        await vm.loadForecast()

        XCTAssertEqual(api.fetchCount, 0, "an all-dormant dashboard makes no network call (spec 14 §1)")
        XCTAssertNil(vm.forecast)
        XCTAssertNil(vm.errorMessage)
        XCTAssertFalse(vm.isLoading, "'Checking conditions…' appears only once ≥1 Activity is live")
        XCTAssertTrue(vm.hasActivities, "dormant activities still exist — this is NOT the empty state")
        XCTAssertFalse(vm.hasLiveActivities)
    }

    func testConfirmingARangeOnADormantActivityTriggersTheFirstPost() async {
        let dormantSeeds = Fixtures.liveSeeds.map { seed -> AuthoredActivity in
            var copy = seed
            copy.window = nil
            return copy
        }
        let (vm, api, _, store, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                            seeds: dormantSeeds)
        await vm.loadForecast()
        XCTAssertEqual(api.fetchCount, 0)

        let refetch = expectation(description: "leaving dormancy triggers the first rating request")
        api.onFetch = { refetch.fulfill() }
        var confirmed = store.activities[0]
        confirmed.window = WindowSpec(startHour: 6, endHour: 10)
        store.update(confirmed)

        await fulfillment(of: [refetch], timeout: 2)
        XCTAssertEqual(api.capturedActivities?.map(\.id), [confirmed.id],
                       "only the now-live Activity POSTs; its dormant sibling stays excluded")
    }

    func testProjectsAuthoredWindowIntoTheRequest() async throws {
        let (vm, api, _, store, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])), seeds: [])
        store.add(AuthoredActivity(id: "n1", label: "Stargazing", iconSymbol: "moon.stars.fill",
                                   templateOrigin: nil,
                                   displayMetrics: ["cloudCover"],
                                   thresholds: ["cloudCover": Threshold(max: 20, required: true)],
                                   window: WindowSpec(startHour: 22, endHour: 4)))

        await vm.loadForecast()

        let sent = try XCTUnwrap(api.capturedActivities?.first)
        XCTAssertEqual(sent.window?.startHour, 22)
        XCTAssertEqual(sent.window?.endHour, 4)
    }

    // MARK: empty-list state — never POST an empty activities[]

    func testEmptyStoreSkipsThePostEntirely() async {
        let (vm, api, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])), seeds: [])

        await vm.loadForecast()

        XCTAssertEqual(api.fetchCount, 0, "ADR-0005 requires non-empty activities — no POST when the list is empty")
        XCTAssertNil(vm.forecast)
        XCTAssertNil(vm.errorMessage)
        XCTAssertFalse(vm.isLoading)
        XCTAssertFalse(vm.hasActivities)
    }

    func testDeletingAllActivitiesLandsTheEmptyStateAndStopsPosting() async {
        let (vm, api, _, store, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])))

        XCTAssertTrue(vm.hasActivities)
        store.delete(id: "cycling")
        store.delete(id: "fishing-lite")

        XCTAssertFalse(vm.hasActivities,
                       "no showcase re-seed — deleting everything lands the Add-CTA empty state")

        await vm.loadForecast()
        XCTAssertEqual(api.fetchCount, 0, "an empty dashboard makes no network call")
    }

    // MARK: store mutations trigger a refetch

    func testStoreMutationTriggersRefetch() async {
        let (vm, api, _, store, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])))
        await vm.loadForecast()
        XCTAssertEqual(api.fetchCount, 1)

        let refetch = expectation(description: "store mutation triggers a refetch")
        api.onFetch = { refetch.fulfill() }
        store.add(AuthoredActivity(id: "p1", label: "Padel", iconSymbol: "questionmark.circle",
                                   templateOrigin: nil,
                                   displayMetrics: ["temp"],
                                   thresholds: [:],
                                   window: WindowSpec(startHour: 16, endHour: 19)))

        await fulfillment(of: [refetch], timeout: 2)
        XCTAssertEqual(api.capturedActivities?.map(\.id), ["cycling", "fishing-lite", "p1"])
    }

    func testHomeLocationChangeTriggersRefetch() async {
        let (vm, api, _, _, preferences) = makeVM(result: .success(Fixtures.makeForecast(activities: [])))
        await vm.loadForecast()

        let refetch = expectation(description: "home-location change triggers a refetch")
        api.onFetch = { refetch.fulfill() }
        preferences.homeLocation = SavedLocation(name: "Fujairah", lat: 25.1288, lon: 56.3265)

        await fulfillment(of: [refetch], timeout: 2)
        XCTAssertEqual(api.capturedLat, 25.1288)
    }

    // MARK: late GPS fix — re-rate once when it moves the forecast

    func testFirstFixAfterNoLocationLoadTriggersTheFirstFetch() async {
        let (vm, api, locationProvider, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                                       location: nil)
        await vm.loadForecast()
        XCTAssertEqual(api.fetchCount, 0, "no location anywhere in the chain → the first load never POSTed")
        XCTAssertTrue(vm.hasNoLocation)

        let fetch = expectation(description: "the first granted fix triggers the first load")
        api.onFetch = { fetch.fulfill() }
        locationProvider.location = CLLocation(latitude: 37.3349, longitude: -122.0090)

        await fulfillment(of: [fetch], timeout: 2)
        XCTAssertEqual(api.capturedLat, 37.3349, "the fetch uses the fresh fix")
    }

    func testGpsFixNearTheFetchedCoordinateDoesNotRefetch() async {
        let (vm, api, locationProvider, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])))
        await vm.loadForecast()
        XCTAssertEqual(api.fetchCount, 1, "the first load rates the seeded fix")

        locationProvider.location = CLLocation(latitude: 25.2048, longitude: 55.2708)
        // A reload would run in its own Task: give it time to reach the API.
        try? await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(api.fetchCount, 1, "a fix that doesn't move the forecast must not refetch")
    }

    func testAuthorizationGrantWarmsAFreshFix() {
        let (vm, _, locationProvider, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                                     location: nil)

        withExtendedLifetime(vm) {
            locationProvider.authorizationStatus = .authorizedWhenInUse
            XCTAssertTrue(locationProvider.requestLocationCalled,
                          "a grant (from the prompt or system Settings) must request a fix so the dashboard revives")
        }
    }

    func testGpsFixWhileHomeLocationSetDoesNotRefetch() async {
        PreferencesStore(defaults: defaults).homeLocation = SavedLocation(name: "Fujairah", lat: 25.1288, lon: 56.3265)
        let (vm, api, locationProvider, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])))
        await vm.loadForecast()
        XCTAssertEqual(api.fetchCount, 1)
        XCTAssertEqual(api.capturedLat, 25.1288, "the home location covers the fetch")

        locationProvider.location = CLLocation(latitude: 37.3349, longitude: -122.0090)
        // A reload would run in its own Task: give it time to reach the API.
        try? await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(api.fetchCount, 1,
                       "while a home location covers the fetch, GPS movement is irrelevant")
    }

    // MARK: issue #19 — an already-authorized launch with an empty store

    /// Waits (bounded) for `condition`, yielding the main actor between
    /// checks so queued sink work and fix deliveries can run.
    private func waitUntil(timeout: TimeInterval = 2, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    /// Cell 3: location already granted (no prompt this launch), no
    /// Activity yet. The first load must ask for a fix, and the fix must
    /// name the header — "No location" with permission granted is #19.
    func testAuthorizedLaunchWithAnEmptyStoreRequestsAFixAndNamesTheLocation() async {
        let (vm, api, locationProvider, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                                       location: nil, authorization: .authorizedWhenInUse,
                                                       seeds: [])
        locationProvider.fixOnRequest = CLLocation(latitude: 25.2048, longitude: 55.2708)

        await vm.loadForecast()

        XCTAssertTrue(locationProvider.requestLocationCalled,
                      "authorized → the first load asks for a fix even with no Activity (#19)")
        await waitUntil { vm.activeLocationName != nil }
        XCTAssertEqual(vm.activeLocationName, "Current location", "the delivered fix names the header")
        XCTAssertFalse(vm.hasNoLocation)
        XCTAssertEqual(api.fetchCount, 0, "an empty store still never POSTs")
    }

    /// Cell 7: allow on the first run, quit, reopen — a NEW view-model
    /// whose authorization is already granted behaves exactly like cell 3.
    func testRelaunchWithAuthorizationAlreadyGrantedNamesTheLocation() async {
        let (first, _, firstProvider, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                                     location: nil, authorization: .notDetermined, seeds: [])
        firstProvider.fixOnRequest = CLLocation(latitude: 25.2048, longitude: 55.2708)
        await first.loadForecast()
        firstProvider.authorizationStatus = .authorizedWhenInUse
        await waitUntil { first.activeLocationName != nil }
        XCTAssertEqual(first.activeLocationName, "Current location", "first run: the grant names the header")

        let (relaunched, _, provider, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                                     location: nil, authorization: .authorizedWhenInUse,
                                                     seeds: [])
        provider.fixOnRequest = CLLocation(latitude: 25.2048, longitude: 55.2708)

        await relaunched.loadForecast()

        XCTAssertTrue(provider.requestLocationCalled, "the relaunch asks for a fix without a prompt")
        await waitUntil { relaunched.activeLocationName != nil }
        XCTAssertEqual(relaunched.activeLocationName, "Current location")
        XCTAssertFalse(relaunched.hasNoLocation)
    }

    /// Nothing records a fetched coordinate on the empty path, so a fix
    /// that reloaded would request again: fix → reload → request → fix.
    func testWithAnEmptyStoreADeliveredFixRequestsNoFurtherFix() async {
        let (vm, _, locationProvider, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                                     location: nil, authorization: .authorizedWhenInUse,
                                                     seeds: [])
        locationProvider.fixOnRequest = CLLocation(latitude: 25.2048, longitude: 55.2708)

        await vm.loadForecast()
        await waitUntil { vm.activeLocationName != nil }
        try? await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(locationProvider.requestLocationCount, 1,
                       "one load, one request — the delivered fix must not loop back into another")
        XCTAssertEqual(vm.activeLocationName, "Current location")
    }

    // MARK: issue #19 — a failed or slow fix

    /// Counts the retry waits the view-model starts; each returns at once.
    @MainActor
    private final class RetryWaitSpy {
        var count = 0
    }

    private func makeRetryVM(authorization: CLAuthorizationStatus = .authorizedWhenInUse,
                             seeds: [AuthoredActivity] = [])
        -> (DashboardViewModel, FakeLocationProvider, RetryWaitSpy) {
        let spy = RetryWaitSpy()
        let (vm, _, provider, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                             location: nil, authorization: authorization, seeds: seeds,
                                             locationRetryWait: { @MainActor in spy.count += 1 })
        return (vm, provider, spy)
    }

    func testAFailedFixSchedulesExactlyOneRetry() async {
        let (vm, provider, spy) = makeRetryVM()
        await vm.loadForecast()
        XCTAssertEqual(provider.requestLocationCount, 1)

        provider.failFix()
        await waitUntil { provider.requestLocationCount == 2 }
        try? await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(spy.count, 1, "one failure → one retry wait")
        XCTAssertEqual(provider.requestLocationCount, 2, "the retry asks for a fix once")
    }

    func testASecondFailureSchedulesNoRetryUntilTheNextForeground() async {
        let (vm, provider, spy) = makeRetryVM()
        await vm.loadForecast()
        provider.failFix()
        await waitUntil { provider.requestLocationCount == 2 }

        provider.failFix()
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(spy.count, 1, "the retry is spent — a second failure schedules none")
        XCTAssertEqual(provider.requestLocationCount, 2, "no failure → retry → failure loop")

        await vm.returnToForeground()
        XCTAssertEqual(provider.requestLocationCount, 3, "a return to the foreground asks again")
        provider.failFix()
        await waitUntil { provider.requestLocationCount == 4 }
        XCTAssertEqual(spy.count, 2, "the foreground restored the one retry")
        XCTAssertEqual(provider.requestLocationCount, 4)
    }

    func testAFailureWhileDeniedIsNotRetried() async {
        let (vm, provider, spy) = makeRetryVM(authorization: .denied)
        await vm.loadForecast()

        provider.failFix()
        try? await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(spy.count, 0, "denied is not a failed fix to retry")
        XCTAssertEqual(provider.requestLocationCount, 0)
    }

    // MARK: issue #19 — the empty first screen's location buttons

    func testEmptyScreenButtonsHiddenWhileThePromptIsUnanswered() async {
        let (vm, _, _) = makeRetryVM(authorization: .notDetermined)
        await vm.loadForecast()
        XCTAssertTrue(vm.hasNoLocation)
        XCTAssertFalse(vm.showsLocationActionsOnEmptyScreen, "the prompt is the way forward — no buttons under it")
    }

    func testEmptyScreenButtonsHiddenWhileAFixIsPending() async {
        let (vm, provider, _) = makeRetryVM()
        await vm.loadForecast()
        XCTAssertEqual(provider.requestLocationCount, 1)
        XCTAssertTrue(vm.hasNoLocation)
        XCTAssertFalse(vm.showsLocationActionsOnEmptyScreen, "the allow path must not flash the buttons")
    }

    func testEmptyScreenButtonsShowAfterAFailedFix() async {
        let (vm, provider, _) = makeRetryVM()
        await vm.loadForecast()

        provider.failFix()
        await waitUntil { vm.showsLocationActionsOnEmptyScreen }

        XCTAssertTrue(vm.showsLocationActionsOnEmptyScreen, "a failed fix with nothing resolved → a way forward")
    }

    func testEmptyScreenButtonsGoOnceAFixLands() async {
        let (vm, provider, _) = makeRetryVM()
        await vm.loadForecast()
        provider.failFix()
        await waitUntil { vm.showsLocationActionsOnEmptyScreen }
        XCTAssertTrue(vm.showsLocationActionsOnEmptyScreen, "precondition: the failure showed them")

        provider.location = CLLocation(latitude: 25.2048, longitude: 55.2708)
        await waitUntil { vm.activeLocationName != nil }

        XCTAssertEqual(vm.activeLocationName, "Current location")
        XCTAssertFalse(vm.showsLocationActionsOnEmptyScreen)
    }

    func testEmptyScreenButtonsShowWhenDeniedOrRestricted() async {
        for status in [CLAuthorizationStatus.denied, .restricted] {
            let (vm, _, _) = makeRetryVM(authorization: status)
            await vm.loadForecast()
            XCTAssertTrue(vm.showsLocationActionsOnEmptyScreen, "status \(status.rawValue) → the buttons")
        }
    }

    func testEmptyScreenButtonsHiddenWhenAHomeResolves() async {
        let (vm, _, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])),
                                      location: nil, authorization: .denied, seeds: [],
                                      home: SavedLocation(name: "Bangkok", lat: 13.7563, lon: 100.5018))
        await vm.loadForecast()
        XCTAssertEqual(vm.activeLocationName, "Bangkok")
        XCTAssertFalse(vm.showsLocationActionsOnEmptyScreen, "a resolved location needs no way forward")
    }

    func testEmptyScreenButtonsNeverShowWithActivities() async {
        let (vm, _, _) = makeRetryVM(authorization: .denied, seeds: Fixtures.liveSeeds)
        await vm.loadForecast()
        XCTAssertTrue(vm.hasNoLocation)
        XCTAssertFalse(vm.showsLocationActionsOnEmptyScreen,
                       "with Activities the no-location state already carries the buttons")
    }

    // MARK: authored-activity lookups (icon + nocturnal labels)

    func testAuthoredLookupExposesIconAndNocturnality() {
        let (vm, _, _, store, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])), seeds: [])
        store.add(AuthoredActivity(id: "n1", label: "Stargazing", iconSymbol: "moon.stars.fill",
                                   templateOrigin: nil,
                                   displayMetrics: ["cloudCover"],
                                   thresholds: [:],
                                   window: WindowSpec(startHour: 22, endHour: 4)))

        XCTAssertEqual(vm.iconSymbol(forActivityId: "n1"), "moon.stars.fill")
        XCTAssertTrue(vm.isNocturnal(activityId: "n1"))
        XCTAssertFalse(vm.isNocturnal(activityId: "unknown"))
        XCTAssertNil(vm.iconSymbol(forActivityId: "unknown"))
    }

    // MARK: cardDay — day 0 only, no roll-forward (ADR-0004 amendment)

    func testCardDayReturnsDayZeroWhenTodayWindowed() {
        let days = [
            Fixtures.makeDay(dayIndex: 0, rating: "good", startIndex: 1, endIndex: 3, duration: 2),
            Fixtures.makeDay(dayIndex: 1, rating: "perfect", startIndex: 30, endIndex: 35, duration: 5),
        ]
        let (vm, _, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])))

        let day = vm.cardDay(for: Fixtures.makeActivity(days: days))

        XCTAssertEqual(day?.dayIndex, 0)
        XCTAssertEqual(day?.rating, .good, "day 0 renders as-is — a later Perfect is irrelevant to the card")
    }

    // Guards the cancelled roll-forward (ADR-0004 amendment): the old rule
    // returned dayIndex 2 ("soonest actionable") here.
    func testCardDayReturnsNilWhenTodayNilEvenWithLaterWindows() {
        let days = [
            Fixtures.makeDay(dayIndex: 0),
            Fixtures.makeDay(dayIndex: 1),
            Fixtures.makeDay(dayIndex: 2, rating: "good", startIndex: 52, endIndex: 55, duration: 3),
            Fixtures.makeDay(dayIndex: 3, rating: "perfect", startIndex: 80, endIndex: 90, duration: 10),
        ]
        let (vm, _, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])))

        XCTAssertNil(vm.cardDay(for: Fixtures.makeActivity(days: days)))
    }

    func testCardDayReturnsNilWhenAllDaysNil() {
        let days = (0..<8).map { Fixtures.makeDay(dayIndex: $0) }
        let (vm, _, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])))

        XCTAssertNil(vm.cardDay(for: Fixtures.makeActivity(days: days)))
    }

    // MARK: window helpers — global indices, no per-day offset math

    func testWindowStartHourUsesGlobalIndex() async {
        let day = Fixtures.makeDay(dayIndex: 2, rating: "good", startIndex: 52, endIndex: 55, duration: 3)
        let (vm, _, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [], hourCount: 60)))
        await vm.loadForecast()

        XCTAssertEqual(vm.windowStartHour(for: day)?.index, 52)
    }

    func testWindowStartHourNilWhenNoIndices() async {
        let (vm, _, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])))
        await vm.loadForecast()

        XCTAssertNil(vm.windowStartHour(for: Fixtures.makeDay(dayIndex: 1)))
    }

    func testWindowStartHourNilWhenOutOfRange() async {
        let day = Fixtures.makeDay(dayIndex: 0, rating: "good", startIndex: 99, endIndex: 104, duration: 5)
        let (vm, _, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [], hourCount: 60)))
        await vm.loadForecast()

        XCTAssertNil(vm.windowStartHour(for: day))
    }

    func testWindowHoursReturnsHalfOpenSlice() async {
        let day = Fixtures.makeDay(dayIndex: 2, rating: "good", startIndex: 52, endIndex: 55, duration: 3)
        let (vm, _, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [], hourCount: 60)))
        await vm.loadForecast()

        let hours = vm.windowHours(for: day)

        XCTAssertEqual(hours.map(\.index), [52, 53, 54], "endIndex is exclusive")
    }

    func testWindowHoursEmptyWhenIndicesNilOrOutOfRange() async {
        let (vm, _, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [], hourCount: 60)))
        await vm.loadForecast()

        XCTAssertTrue(vm.windowHours(for: Fixtures.makeDay(dayIndex: 0)).isEmpty)
        let outOfRange = Fixtures.makeDay(dayIndex: 0, rating: "good", startIndex: 58, endIndex: 70, duration: 12)
        XCTAssertTrue(vm.windowHours(for: outOfRange).isEmpty)
    }

    // MARK: today-only card (owner ruling 2026-10-02 — reverses the
    // 2026-09-01 passed-range fall-forward; the week lives in the dot row).

    // The fixture forecast starts 16:00 Dubai — the 6–10am seed's Range has
    // fully passed today. It used to fall forward to tomorrow (day 1); the
    // card is now today-only, so it stays on day 0.
    func testCardIsTodayOnlyEvenWhenTheRangePassedToday() async {
        let (vm, _, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])))
        await vm.loadForecast()

        XCTAssertTrue(vm.rangeHasPassedToday(WindowSpec(startHour: 6, endHour: 10)),
                      "precondition: this is the old fall-forward case")
        // Deliberate value pin: owner ruling 2026-10-02 (the card is
        // today-only). `cardDayIndex` is a constant; this one assert keeps
        // a return of the fall-forward visible.
        XCTAssertEqual(vm.cardDayIndex(for: Fixtures.cycling), 0)
    }

    // MARK: collapsed-card pruning — deleting an Activity forgets its chevron

    func testDeletingAnActivityPrunesItsCollapsedCardId() async {
        let (vm, _, _, store, preferences) = makeVM(result: .success(Fixtures.makeForecast(activities: [])))
        preferences.toggleCardCollapsed(Fixtures.cycling.id)
        preferences.toggleCardCollapsed(Fixtures.fishingLite.id)

        store.delete(id: Fixtures.cycling.id)

        XCTAssertEqual(vm.preferences.collapsedCardIds, [Fixtures.fishingLite.id])
    }

    func testRangeHasPassedTodayReadsTheForecastNotTheClock() async {
        let (vm, _, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])))
        await vm.loadForecast()

        XCTAssertTrue(vm.rangeHasPassedToday(WindowSpec(startHour: 6, endHour: 10)))
        XCTAssertFalse(vm.rangeHasPassedToday(WindowSpec(startHour: 15, endHour: 19)))
        XCTAssertFalse(vm.rangeHasPassedToday(WindowSpec(startHour: 22, endHour: 2)),
                       "a wrapped Range never passes — tonight is always ahead or ongoing")
    }

    // MARK: review reveal — the draft's card, computed by the server

    func testReviewPreviewSendsTheDraftAndReadsTheReplysCard() async throws {
        let rated = Fixtures.makeActivity(days: [Fixtures.makeDay(dayIndex: 0, rating: "perfect",
                                                                  startIndex: 0, endIndex: 3, duration: 3)])
        let (vm, api, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [rated])))
        await vm.loadForecast()

        let result = await vm.reviewPreview(for: Fixtures.cycling)
        let preview = try XCTUnwrap(result)
        XCTAssertEqual(api.capturedActivities?.map(\.id), [Fixtures.cycling.id], "one call, the draft alone")
        XCTAssertEqual(preview.rating.activityId, rated.activityId)
        XCTAssertEqual(preview.day?.rating, .perfect)
        XCTAssertEqual(preview.weekDots.count, 7)
    }

    func testReviewPreviewNilWithoutAForecast() async {
        let (vm, _, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [])))
        let preview = await vm.reviewPreview(for: Fixtures.cycling)
        XCTAssertNil(preview, "no forecast yet → the empty-ring card")
    }

    func testReviewPreviewNilWhenTheCallFails() async {
        let rated = Fixtures.makeActivity(days: [Fixtures.makeDay(dayIndex: 0)])
        let (vm, api, _, _, _) = makeVM(result: .success(Fixtures.makeForecast(activities: [rated])))
        await vm.loadForecast()
        api.result = .failure(URLError(.notConnectedToInternet))
        let preview = await vm.reviewPreview(for: Fixtures.cycling)
        XCTAssertNil(preview, "a failed call keeps the empty-ring card")
    }
}
