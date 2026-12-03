import CoreLocation
import XCTest
@testable import TimeIt

/// Dust Alert is no longer offered: the reading is not available from the
/// forecast data. The app's metric list drops it, and a one-time step on the
/// first launch of this build removes it from every stored Activity — from the readings shown and from the limits. The
/// server still sends `dustAlert` in each hour; decoding keeps tolerating it.
@MainActor
final class RetiredMetricMigrationTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!
    private var preferences: PreferencesStore!
    private var api: FakeDevicesAPI!
    private var keychain: FakeKeychain!
    private let nowDate = Date(timeIntervalSince1970: 1_755_400_000)

    override func setUp() {
        super.setUp()
        suiteName = "RetiredMetricMigrationTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        preferences = PreferencesStore(defaults: defaults)
        api = FakeDevicesAPI()
        keychain = FakeKeychain()
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    // MARK: stored lists, in the shape the previous build stores

    /// A beach run: dust shown and limited, beside readings that stay.
    private static let beachRunJSON = #"""
    {"id":"6A1F0C3E-2B4D-4E5F-8A9B-0C1D2E3F4A5B","label":"Beach run","iconSymbol":"figure.run",\#
    "displayMetrics":["temp","dustAlert","uV"],\#
    "thresholds":{"temp":{"min":18,"max":32,"required":true},"dustAlert":{"required":true,"type":"flag","forbidTrue":true}},\#
    "window":{"startHour":6,"endHour":10}}
    """#

    /// Dust was its only reading.
    private static let dustOnlyJSON = #"""
    {"id":"7B2E1D4F-3C5A-4F6B-9C0D-1E2F3A4B5C6D","label":"Desert drive","iconSymbol":"car.fill",\#
    "displayMetrics":["dustAlert"],\#
    "thresholds":{"dustAlert":{"required":false,"type":"flag","forbidTrue":true}},\#
    "window":{"startHour":16,"endHour":19}}
    """#

    /// Dust was its only limit; other readings are shown, not judged.
    private static let dustOnlyLimitJSON = #"""
    {"id":"9D4A3F6B-5E7C-4B8D-9E2F-3A4B5C6D7E8F","label":"Sand bashing","iconSymbol":"car.fill",\#
    "displayMetrics":["temp","dustAlert","windSpeed"],\#
    "thresholds":{"dustAlert":{"required":true,"type":"flag","forbidTrue":true}},\#
    "window":{"startHour":15,"endHour":18}}
    """#

    /// No dust at all — must come through untouched.
    private static let stargazingJSON = #"""
    {"id":"8C3F2E5A-4D6B-4A7C-8D1E-2F3A4B5C6D7E","label":"Stargazing","iconSymbol":"moon.stars.fill",\#
    "displayMetrics":["cloudCover","moon"],\#
    "thresholds":{"cloudCover":{"max":20,"required":true}},\#
    "window":{"startHour":22,"endHour":2}}
    """#

    private static let beachRunId = "6A1F0C3E-2B4D-4E5F-8A9B-0C1D2E3F4A5B"
    private static let dustOnlyId = "7B2E1D4F-3C5A-4F6B-9C0D-1E2F3A4B5C6D"
    private static let stargazingId = "8C3F2E5A-4D6B-4A7C-8D1E-2F3A4B5C6D7E"
    private static let dustOnlyLimitId = "9D4A3F6B-5E7C-4B8D-9E2F-3A4B5C6D7E8F"

    private func storeList(_ activityJSONs: [String]) {
        let listJSON = "[" + activityJSONs.joined(separator: ",") + "]"
        defaults.set(Data(listJSON.utf8), forKey: ActivityStore.storageKey)
    }

    /// One launch of this build: the store loads (and migrates) what is stored.
    private func launchStore() -> ActivityStore {
        ActivityStore(defaults: defaults)
    }

    private func activity(_ id: String, in store: ActivityStore,
                          file: StaticString = #filePath, line: UInt = #line) throws -> AuthoredActivity {
        try XCTUnwrap(store.activities.first { $0.id == id }, "\(id) is kept", file: file, line: line)
    }

    private func storedListMentionsDust() -> Bool {
        let stored = defaults.data(forKey: ActivityStore.storageKey) ?? Data()
        return String(decoding: stored, as: UTF8.self).contains("dustAlert")
    }

    // MARK: the metric list

    func testTheMetricListNoLongerOffersDustAlert() {
        let catalog = StaticMetricCatalog()
        XCTAssertNil(catalog.descriptor(for: "dustAlert"))
        XCTAssertFalse(catalog.liveKeys.contains("dustAlert"))
        XCTAssertFalse(catalog.metrics.contains { $0.kind == .flag },
                       "dust was the only on/off reading the list offered")
    }

    func testAScreenShowsOnlyReadingsTheListOffers() {
        // A saved forecast rated before this build still echoes dust.
        XCTAssertEqual(StaticMetricCatalog().offeredMetrics(in: ["temp", "dustAlert", "uV"]), ["temp", "uV"])
        XCTAssertEqual(StaticMetricCatalog().offeredMetrics(in: ["humidity", "moon"]), ["humidity", "moon"],
                       "every offered reading stays, in its order")
    }

    // MARK: the one-time step

    func testItRemovesDustFromTheReadingsAndTheLimitsAndKeepsEverythingElse() throws {
        storeList([Self.beachRunJSON, Self.stargazingJSON])

        let store = launchStore()

        let beachRun = try activity(Self.beachRunId, in: store)
        XCTAssertEqual(beachRun.displayMetrics, ["temp", "uV"], "dust leaves the readings, the order stays")
        XCTAssertEqual(beachRun.thresholds, ["temp": Threshold(min: 18, max: 32, required: true)],
                       "dust leaves the limits")
        XCTAssertEqual(beachRun.label, "Beach run")
        XCTAssertEqual(beachRun.iconSymbol, "figure.run")
        XCTAssertEqual(beachRun.window, WindowSpec(startHour: 6, endHour: 10), "the Range is untouched")
        XCTAssertTrue(beachRun.isValid, "what is left is a valid Activity")

        let stargazing = try activity(Self.stargazingId, in: store)
        XCTAssertEqual(stargazing.displayMetrics, ["cloudCover", "moon"])
        XCTAssertEqual(stargazing.thresholds, ["cloudCover": Threshold(max: 20, required: true)])
        XCTAssertEqual(stargazing.window, WindowSpec(startHour: 22, endHour: 2))
        XCTAssertEqual(store.activities.map(\.id), [Self.beachRunId, Self.stargazingId], "same list, same order")

        XCTAssertFalse(storedListMentionsDust(), "the change is saved, not just shown")
        XCTAssertEqual(launchStore().activities, store.activities, "and loads back the same")
        XCTAssertTrue(store.strippedRetiredMetricsOnLoad)
    }

    func testAnActivityWhoseOnlyReadingWasDustIsKeptAndParked() throws {
        storeList([Self.dustOnlyJSON, Self.stargazingJSON])

        let store = launchStore()

        let parked = try activity(Self.dustOnlyId, in: store)
        XCTAssertEqual(parked.label, "Desert drive", "kept, under its own id and name")
        XCTAssertEqual(parked.displayMetrics, [])
        XCTAssertEqual(parked.thresholds, [:])
        XCTAssertTrue(parked.isDormant, "parked: it waits for the user, and is never sent")
        XCTAssertEqual(store.activities.map(\.id), [Self.dustOnlyId, Self.stargazingId])
        XCTAssertTrue(try activity(Self.dustOnlyId, in: launchStore()).isDormant, "still kept next launch")
    }

    /// Left with readings but no limit, it would rate every hour Perfect and
    /// push alerts from nothing: it is parked too, and never sent.
    func testAnActivityWhoseOnlyLimitWasDustIsParkedAndNeverSent() async throws {
        persistOptedInInstall()
        storeList([Self.dustOnlyLimitJSON, Self.stargazingJSON])

        let store = launchStore()

        let parked = try activity(Self.dustOnlyLimitId, in: store)
        XCTAssertEqual(parked.label, "Sand bashing", "kept, under its own id and name")
        XCTAssertEqual(parked.displayMetrics, ["temp", "windSpeed"], "its other readings stay")
        XCTAssertEqual(parked.thresholds, [:])
        XCTAssertTrue(parked.isDormant, "parked: it asks for a Range and is never sent")
        XCTAssertTrue(try activity(Self.dustOnlyLimitId, in: launchStore()).isDormant, "still parked next launch")

        let registration = launchRegistration(store: store)
        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()
        XCTAssertEqual(api.puts.count, 1)
        XCTAssertEqual(api.puts.first?.body.activities.map(\.id), [Self.stargazingId],
                       "no snapshot carries the parked Activity")
    }

    /// An Activity that was already shown-not-judged before the update (no
    /// limit, no dust) is not the step's business: it is left as it was.
    func testAnActivityWithNoLimitAndNoDustIsLeftAlone() throws {
        let noLimitJSON = Self.stargazingJSON
            .replacingOccurrences(of: #"{"cloudCover":{"max":20,"required":true}}"#, with: "{}")
        storeList([noLimitJSON])

        let stargazing = try activity(Self.stargazingId, in: launchStore())

        XCTAssertEqual(stargazing.thresholds, [:])
        XCTAssertFalse(stargazing.isDormant, "not parked: the step changed nothing")
    }

    /// The older clean-up deletes parked cards left over from the retired
    /// sample Activities. A card parked here is the user's own and must
    /// survive it, even under one of those old ids.
    func testAParkedActivityUnderAnOldSampleIdIsStillKept() throws {
        let oldSampleJSON = Self.dustOnlyJSON.replacingOccurrences(of: Self.dustOnlyId, with: "fishing-lite")
        storeList([oldSampleJSON])

        XCTAssertEqual(launchStore().activities.map(\.id), ["fishing-lite"])
        XCTAssertEqual(launchStore().activities.map(\.id), ["fishing-lite"], "and on every later launch")
    }

    func testItRunsOnceOnly() {
        storeList([Self.beachRunJSON])
        _ = launchStore()
        XCTAssertTrue(defaults.bool(forKey: ActivityStore.retiredMetricStripKey), "the stored marker is set")

        // A list that mentions dust after the step has run is left as it is.
        storeList([Self.beachRunJSON])
        let second = launchStore()

        XCTAssertFalse(second.strippedRetiredMetricsOnLoad)
        XCTAssertTrue(storedListMentionsDust(), "the marker stops a second run")
    }

    func testAnInstallWithNoDustIsLeftByteForByte() {
        storeList([Self.stargazingJSON])
        let storedBefore = defaults.data(forKey: ActivityStore.storageKey)

        let store = launchStore()

        XCTAssertEqual(defaults.data(forKey: ActivityStore.storageKey), storedBefore)
        XCTAssertFalse(store.strippedRetiredMetricsOnLoad)
        XCTAssertTrue(defaults.bool(forKey: ActivityStore.retiredMetricStripKey), "stamped all the same")
    }

    func testAFreshInstallIsOnlyStamped() {
        let store = launchStore()

        XCTAssertTrue(store.activities.isEmpty)
        XCTAssertFalse(store.strippedRetiredMetricsOnLoad)
        XCTAssertTrue(defaults.bool(forKey: ActivityStore.retiredMetricStripKey))
    }

    func testAListThatNoLongerDecodesIsLeftForTheRecoveryCopy() {
        let undecodable = Data(#"[{"id":"x","displayMetrics":["dustAlert"],"unknownShape":"#.utf8)
        defaults.set(undecodable, forKey: ActivityStore.storageKey)

        let store = launchStore()

        XCTAssertFalse(store.strippedRetiredMetricsOnLoad)
        XCTAssertEqual(defaults.data(forKey: ActivityStore.storageKey), undecodable, "never overwritten")
        XCTAssertEqual(defaults.data(forKey: ActivityStore.recoveryKey), undecodable, "and kept for recovery")
    }

    // MARK: the server's copy

    /// An opted-in install whose server copy is up to date: the token
    /// receipt alone would send nothing.
    private func persistOptedInInstall() {
        defaults.set(true, forKey: DeviceRegistration.enabledKey)
        defaults.set("aabbcc00", forKey: DeviceRegistration.lastSentTokenKey)
        defaults.set(nowDate, forKey: DeviceRegistration.lastUpsertAtKey)
        preferences.homeLocation = SavedLocation(name: "Dubai Marina", lat: 25.08, lon: 55.14)
    }

    private func launchRegistration(store: ActivityStore) -> DeviceRegistration {
        DeviceRegistration(api: api,
                           keychain: keychain,
                           store: store,
                           preferences: preferences,
                           locationProvider: FakeLocationProvider(),
                           authorizer: FakePushAuthorizer(),
                           registerForRemoteNotifications: {},
                           unregisterForRemoteNotifications: {},
                           defaults: defaults,
                           now: { [nowDate] in nowDate })
    }

    private func encodedBody(_ body: DeviceSnapshotBody) throws -> String {
        String(decoding: try JSONEncoder().encode(body), as: UTF8.self)
    }

    func testTheServerGetsExactlyOneSnapshotWithoutDust() async throws {
        persistOptedInInstall()
        storeList([Self.beachRunJSON, Self.dustOnlyJSON, Self.stargazingJSON])

        let registration = launchRegistration(store: launchStore())
        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()

        XCTAssertEqual(api.puts.count, 1, "one PUT, although the token is unchanged and fresh")
        let body = try XCTUnwrap(api.puts.first?.body)
        XCTAssertFalse(try encodedBody(body).contains("dustAlert"), "no dust anywhere in the body")
        XCTAssertEqual(body.activities.map(\.id), [Self.beachRunId, Self.stargazingId],
                       "the parked Activity is left out, never sent with no readings")
        XCTAssertFalse(body.activities.contains { $0.displayMetrics.isEmpty })

        // The next launch owes nothing.
        let nextLaunch = launchRegistration(store: launchStore())
        nextLaunch.updateAPNsToken("aabbcc00")
        await nextLaunch.awaitPendingOperations()
        XCTAssertEqual(api.puts.count, 1, "the step and its snapshot happen once")
    }

    func testAnInstallWithNoDustSendsNothingExtra() async {
        persistOptedInInstall()
        storeList([Self.stargazingJSON])

        let registration = launchRegistration(store: launchStore())
        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()

        XCTAssertTrue(api.puts.isEmpty, "nothing changed, so nothing is sent")
    }

    func testNothingIsSentWhenNotificationsAreOff() async {
        persistOptedInInstall()
        defaults.set(false, forKey: DeviceRegistration.enabledKey)
        storeList([Self.beachRunJSON])

        let registration = launchRegistration(store: launchStore())
        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()

        XCTAssertTrue(api.puts.isEmpty)
    }

    // MARK: the upgrade, end to end

    /// A list in the shape the previous build stores, then the first launch of this
    /// one: dust is gone, every Activity is valid or parked, and the
    /// forecast request carries neither dust nor an Activity with no readings.
    func testAfterTheUpgradeTheForecastRequestIsValid() async throws {
        storeList([Self.beachRunJSON, Self.dustOnlyJSON, Self.stargazingJSON])
        preferences.homeLocation = SavedLocation(name: "Dubai Marina", lat: 25.08, lon: 55.14)
        let store = launchStore()
        let ratingService = EchoRatingService()
        let cacheDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RetiredMetricMigrationTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: cacheDirectory) }
        let viewModel = DashboardViewModel(api: ratingService,
                                           locationProvider: FakeLocationProvider(),
                                           store: store,
                                           preferences: preferences,
                                           cache: ForecastCache(fileURL: cacheDirectory.appendingPathComponent("forecast.json")),
                                           deviceTimeZone: TimeZone(identifier: "Asia/Dubai")!,
                                           now: { ISO8601DateFormatter().date(from: "2026-06-19T12:30:00Z")! })

        for activity in store.activities {
            XCTAssertTrue(activity.isValid || activity.isDormant, "\(activity.label) is valid or parked")
        }
        await viewModel.refresh()

        let request = try XCTUnwrap(ratingService.requests.last)
        XCTAssertEqual(request.map(\.id), [Self.beachRunId, Self.stargazingId])
        XCTAssertFalse(request.contains { $0.displayMetrics.contains("dustAlert") || $0.thresholds["dustAlert"] != nil })
        XCTAssertFalse(request.contains { $0.displayMetrics.isEmpty })
        XCTAssertNotNil(viewModel.forecast, "the forecast loads")
    }
}
