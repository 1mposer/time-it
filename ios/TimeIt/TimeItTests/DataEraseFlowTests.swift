import Combine
import CoreLocation
import XCTest
@testable import TimeIt

/// "Delete my data" (owner ruling 29): confirm → stop push sync locally →
/// the erase route with the current install ID → only on 204 a new install
/// ID, then every user store cleared. Any failure deletes nothing and puts
/// the push state back exactly. Units and Appearance are kept.
/// A rating fetch that is held open until released — a dashboard request
/// in flight while the user deletes their data.
final class HeldRatingService: RatingFetching {
    private var heldContinuation: CheckedContinuation<Void, Never>?
    private(set) var fetchCount = 0
    var isHolding: Bool { heldContinuation != nil }

    func fetchRatings(lat: Double, lon: Double, activities: [ActivityInput]) async throws -> ForecastResponse {
        fetchCount += 1
        await withCheckedContinuation { continuation in
            heldContinuation = continuation
        }
        return Fixtures.makeForecast(activities: activities.map {
            ActivityRating(activityId: $0.id, label: $0.label, displayMetrics: $0.displayMetrics,
                           days: [Day(dayIndex: 0, rating: .good, startIndex: 1, endIndex: 3,
                                      duration: 2, score: 50)])
        })
    }

    func release() {
        heldContinuation?.resume()
        heldContinuation = nil
    }
}

@MainActor
final class DataEraseFlowTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!
    private var cacheDirectory: URL!
    private var preferences: PreferencesStore!
    private var store: ActivityStore!
    private var passedDays: PassedDayStore!
    private var forecastCache: ForecastCache!
    private var keychain: FakeKeychain!
    private var api: FakeDevicesAPI!
    private var location: FakeLocationProvider!
    /// The town-name resolver on the test's own defaults suite, so the key
    /// it writes is in the store the erase must clear.
    private var townNames: CurrentTownNameResolver!
    private var registerCalls = 0
    private var unregisterCalls = 0
    private var cancellables: Set<AnyCancellable> = []
    private let nowDate = Date(timeIntervalSince1970: 1_755_400_000)

    /// Every stored key that holds data about the user: the wipe must leave
    /// none of them behind. (The install id lives in the Keychain, checked
    /// separately.)
    private static let wipedDefaultsKeys: [String] = [
        ActivityStore.storageKey,
        ActivityStore.recoveryKey,
        PreferencesStore.homeLocationKey,
        PreferencesStore.lastResolvedLocationKey,
        PreferencesStore.timezoneWarnedHomeKey,
        PreferencesStore.collapsedCardsKey,
        PreferencesStore.exploreModeKey,
        PassedDayStore.storageKey,
        CurrentTownNameResolver.storageKey,
        DeviceRegistration.enabledKey,
        DeviceRegistration.lastSentTokenKey,
        DeviceRegistration.lastUpsertAtKey,
        DeviceRegistration.pendingDeleteKey,
    ]

    /// What a wipe keeps: display settings and app-state markers that say
    /// nothing about the user. Each is seeded by `seedEverything()` with a
    /// non-default value, so "kept" means the seeded value is still stored.
    private func assertKeptSettingsSurvive(file: StaticString = #filePath, line: UInt = #line) {
        let reloadedPreferences = PreferencesStore(defaults: defaults)
        XCTAssertEqual(reloadedPreferences.windSpeedUnit, .knots, "Units", file: file, line: line)
        XCTAssertEqual(reloadedPreferences.appearance, .dark, "Appearance", file: file, line: line)
        XCTAssertTrue(reloadedPreferences.pushCalloutDismissed, "callout dismissed marker", file: file, line: line)
        // No screen reads this marker now. It is not data about the person,
        // so the wipe keeps it.
        XCTAssertTrue(reloadedPreferences.pushCalloutResting, "callout resting marker", file: file, line: line)
        XCTAssertTrue(reloadedPreferences.hasSeenOpening, "opening seen marker", file: file, line: line)
        XCTAssertTrue(defaults.bool(forKey: ActivityStore.build10PurgeKey), "build-10 purge marker", file: file, line: line)
        // Stamped by the store's first load; kept, or a later launch would
        // run the retired-reading step again.
        XCTAssertTrue(defaults.bool(forKey: ActivityStore.retiredMetricStripKey),
                      "retired-reading step marker", file: file, line: line)
    }

    private func assertEveryUserKeyIsGone(file: StaticString = #filePath, line: UInt = #line) {
        for wipedKey in Self.wipedDefaultsKeys {
            XCTAssertNil(defaults.object(forKey: wipedKey), "\(wipedKey) is left in storage", file: file, line: line)
        }
    }

    override func setUp() {
        super.setUp()
        suiteName = "DataEraseFlowTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        cacheDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DataEraseFlowTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        preferences = PreferencesStore(defaults: defaults)
        passedDays = PassedDayStore(defaults: defaults)
        forecastCache = ForecastCache(fileURL: cacheDirectory.appendingPathComponent("forecast.json"))
        keychain = FakeKeychain()
        api = FakeDevicesAPI()
        location = FakeLocationProvider()
        registerCalls = 0
        unregisterCalls = 0
        cancellables = []
    }

    override func tearDown() {
        StubURLProtocol.statusCode = 200
        StubURLProtocol.headers = [:]
        StubURLProtocol.body = Data()
        StubURLProtocol.lastRequestBody = nil
        StubURLProtocol.lastRequest = nil
        FailingURLProtocol.failureCode = .notConnectedToInternet
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: cacheDirectory)
        super.tearDown()
    }

    // MARK: fixtures

    private func liveCycling() -> AuthoredActivity {
        AuthoredActivity(id: "cycling", label: "Cycling", iconSymbol: "bicycle",
                         templateOrigin: nil, displayMetrics: ["temp"],
                         thresholds: ["temp": Threshold(min: 15, max: 35, required: true)],
                         window: WindowSpec(startHour: 6, endHour: 10))
    }

    private func dormantRunning() -> AuthoredActivity {
        AuthoredActivity(id: "running", label: "Running", iconSymbol: "figure.run",
                         templateOrigin: nil, displayMetrics: ["temp"],
                         thresholds: ["temp": Threshold(max: 30, required: true)],
                         window: nil)
    }

    private func padel() -> AuthoredActivity {
        AuthoredActivity(id: "padel", label: "Padel", iconSymbol: "tennis.racket",
                         templateOrigin: nil, displayMetrics: ["temp"],
                         thresholds: ["temp": Threshold(min: 15, max: 35, required: true)],
                         window: WindowSpec(startHour: 17, endHour: 21))
    }

    private func makeRegistration() -> DeviceRegistration {
        DeviceRegistration(api: api,
                           keychain: keychain,
                           store: store,
                           preferences: preferences,
                           locationProvider: location,
                           authorizer: FakePushAuthorizer(),
                           registerForRemoteNotifications: { [weak self] in self?.registerCalls += 1 },
                           unregisterForRemoteNotifications: { [weak self] in self?.unregisterCalls += 1 },
                           defaults: defaults,
                           now: { [nowDate] in nowDate })
    }

    /// `eraseAPI` replaces the fake's erase route — the real client over a
    /// stubbed network, for the failure-message table.
    private func makeFlow(_ registration: DeviceRegistration, eraseAPI: DeviceDataErasing? = nil) -> DataEraseFlow {
        DataEraseFlow(registration: registration,
                      api: eraseAPI ?? api,
                      store: store,
                      preferences: preferences,
                      passedDays: passedDays,
                      forecastCache: forecastCache,
                      townNames: townNames)
    }

    /// An opted-in install with something in every store the wipe owns —
    /// and in every one it keeps. The registration has delivered a token and
    /// synced once, so the push keys are all written.
    private func seedEverything() async throws -> DeviceRegistration {
        store = ActivityStore(defaults: defaults, seeds: [liveCycling(), dormantRunning()])
        defaults.set(Data("an older list that no longer decodes".utf8), forKey: ActivityStore.recoveryKey)
        defaults.set(true, forKey: ActivityStore.build10PurgeKey)
        preferences.homeLocation = SavedLocation(name: "Dubai Marina", lat: 25.08, lon: 55.14)
        preferences.lastResolvedLocation = SavedLocation(name: "Dubai", lat: 25.2, lon: 55.27)
        preferences.timezoneWarnedHome = SavedLocation(name: "Dubai Marina", lat: 25.08, lon: 55.14)
        preferences.collapsedCardIds = ["cycling"]
        preferences.setHeroMode(.explore, for: "cycling")
        preferences.windSpeedUnit = .knots
        preferences.appearance = .dark
        preferences.pushCalloutDismissed = true
        preferences.pushCalloutResting = true
        preferences.hasSeenOpening = true
        passedDays.dismissOverlay(activityId: "cycling", date: "2026-06-19")
        // The phone's own town, saved the way the app saves it: one lookup.
        // A new resolver for every seed: a test that resets the suite and
        // seeds again must not reuse one whose memory already knows the town
        // (it would answer from memory and save nothing). `makeFlow` hands
        // the flow this same resolver.
        townNames = CurrentTownNameResolver(lookup: FakePlaceNameLookup(), defaults: defaults)
        let seededTownName = await townNames.townName(latitude: 25.2048, longitude: 55.2708)
        XCTAssertEqual(seededTownName, "Springfield", "fixture: the town was looked up and saved")
        let response = try JSONDecoder().decode(ForecastResponse.self,
                                                from: Data(Fixtures.forecastResponseJSON(hourCount: 3).utf8))
        forecastCache.store(ForecastCacheEntry(key: "25.08,55.14", fetchedAt: nowDate,
                                               response: response, fingerprints: [:]))
        defaults.set(true, forKey: DeviceRegistration.enabledKey)
        defaults.set(false, forKey: DeviceRegistration.pendingDeleteKey)

        let registration = makeRegistration()
        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()
        XCTAssertEqual(api.puts.count, 1, "fixture: the install has synced once")
        XCTAssertNotNil(defaults.object(forKey: DeviceRegistration.lastSentTokenKey))
        XCTAssertNotNil(defaults.object(forKey: DeviceRegistration.lastUpsertAtKey))
        // So "gone after the wipe" can never pass for a key that was never there.
        for wipedKey in Self.wipedDefaultsKeys {
            XCTAssertNotNil(defaults.object(forKey: wipedKey), "fixture: \(wipedKey) is seeded")
        }
        return registration
    }

    /// Yields until `condition` holds — bounded, so a broken flow fails the
    /// test instead of hanging the suite.
    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = Date().addingTimeInterval(2)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("timed out waiting", file: file, line: line)
                throw CancellationError()
            }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
    }

    /// Dictionary-backed fields encode in any order — sort them to compare bytes.
    private var sortedKeysEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return encoder
    }

    private var storedDefaults: [String: Any] {
        defaults.persistentDomain(forName: suiteName) ?? [:]
    }

    // MARK: success

    func testSuccessEmptiesEveryUserStoreAndKeepsOnlyDisplaySettings() async throws {
        let registration = try await seedEverything()
        let flow = makeFlow(registration)

        await flow.confirmErase()

        XCTAssertTrue(flow.hasErased)
        assertEveryUserKeyIsGone()
        assertKeptSettingsSurvive()
        XCTAssertTrue(store.activities.isEmpty, "Activities, the dormant one included")
        XCTAssertNil(preferences.homeLocation)
        XCTAssertNil(preferences.lastResolvedLocation)
        XCTAssertNil(preferences.timezoneWarnedHome)
        XCTAssertTrue(preferences.collapsedCardIds.isEmpty)
        XCTAssertEqual(preferences.heroMode(for: "cycling"), .report)
        XCTAssertEqual(passedDays.storedDates, [])
        XCTAssertNil(forecastCache.entry(for: "25.08,55.14"), "the saved forecast")
        XCTAssertNil(ForecastCache(fileURL: cacheDirectory.appendingPathComponent("forecast.json"))
            .entry(for: "25.08,55.14"), "and its file")
        XCTAssertFalse(registration.isEnabled, "push is off — a re-opt-in starts a new record")
    }

    /// The erase also empties the resolver the main screen reads: a town
    /// known before is no longer known after, and the next fix is looked up
    /// again.
    func testSuccessForgetsTheTownNamesHeldInMemory() async throws {
        let registration = try await seedEverything()
        XCTAssertEqual(townNames.knownName(latitude: 25.2048, longitude: 55.2708), "Springfield",
                       "fixture: the town is known before the erase")
        let flow = makeFlow(registration)

        await flow.confirmErase()

        XCTAssertNil(townNames.knownName(latitude: 25.2048, longitude: 55.2708))
        let lookedUpAgain = await townNames.townName(latitude: 25.2048, longitude: 55.2708)
        XCTAssertEqual(lookedUpAgain, "Springfield", "a new lookup runs after the erase")
    }

    /// A failed erase deletes nothing: the town stays known and stored.
    func testFailureKeepsTheTownName() async throws {
        let registration = try await seedEverything()
        api.eraseError = DataEraseError.provenNotErased
        let flow = makeFlow(registration)

        await flow.confirmErase()

        XCTAssertFalse(flow.hasErased)
        XCTAssertEqual(townNames.knownName(latitude: 25.2048, longitude: 55.2708), "Springfield")
        XCTAssertNotNil(defaults.object(forKey: CurrentTownNameResolver.storageKey))
    }

    /// In the app the dashboard watches the same stores: a rating fetch in
    /// flight when the wipe lands must not write a forecast or a resolved
    /// location back afterwards.
    func testADashboardFetchInFlightDuringTheWipeWritesNothingBack() async throws {
        let registration = try await seedEverything()
        let ratingService = HeldRatingService()
        let viewModel = DashboardViewModel(api: ratingService,
                                           locationProvider: location,
                                           store: store,
                                           preferences: preferences,
                                           cache: forecastCache,
                                           passedDays: passedDays,
                                           deviceTimeZone: TimeZone(identifier: "Asia/Dubai")!,
                                           now: { [nowDate] in nowDate })
        let refresh = Task { await viewModel.refresh() }
        try await waitUntil { ratingService.isHolding }

        await makeFlow(registration).confirmErase()
        ratingService.release()
        await refresh.value
        for _ in 0..<20 { await Task.yield() }

        assertEveryUserKeyIsGone()
        assertKeptSettingsSurvive()
        XCTAssertNil(forecastCache.entry(for: "25.08,55.14"))
        XCTAssertNil(preferences.lastResolvedLocation)
        XCTAssertNil(viewModel.forecast, "the dashboard is back to its first-launch state")
        XCTAssertEqual(ratingService.fetchCount, 1, "and asks for nothing — no Activity is left")
    }

    func testUnitsAndAppearanceSurviveTheWipe() async throws {
        let registration = try await seedEverything()

        await makeFlow(registration).confirmErase()

        XCTAssertEqual(preferences.windSpeedUnit, .knots)
        XCTAssertEqual(preferences.appearance, .dark)
        let reloaded = PreferencesStore(defaults: defaults)
        XCTAssertEqual(reloaded.windSpeedUnit, .knots, "kept in storage, not just in memory")
        XCTAssertEqual(reloaded.appearance, .dark)
    }

    func testTheEraseRequestCarriesTheOldInstallIdAndANewOneIsMintedBeforeTheStoresClear() async throws {
        let registration = try await seedEverything()
        let oldInstallId = registration.installId
        var installIdWhenTheActivitiesCleared: String?
        store.$activities
            .dropFirst()
            .filter(\.isEmpty)
            .sink { [keychain] _ in
                installIdWhenTheActivitiesCleared = keychain?.storage[DeviceRegistration.installIdKey]
            }
            .store(in: &cancellables)

        await makeFlow(registration).confirmErase()

        XCTAssertEqual(api.erases, [oldInstallId], "one erase, under the install's own (old) id")
        let newInstallId = try XCTUnwrap(keychain.storage[DeviceRegistration.installIdKey])
        XCTAssertNotEqual(newInstallId, oldInstallId, "the install id is rotated")
        XCTAssertNotNil(UUID(uuidString: newInstallId))
        XCTAssertEqual(registration.installId, newInstallId)
        XCTAssertEqual(installIdWhenTheActivitiesCleared, newInstallId,
                       "the new id is stored first, then the stores clear")
    }

    /// The old install's APNs token is forgotten with the rest of the push
    /// state: turning push back on after the erase waits for the token APNs
    /// delivers to the new install instead of sending the old one at once.
    func testReEnablingPushAfterTheEraseWaitsForAFreshToken() async throws {
        let registration = try await seedEverything()
        await makeFlow(registration).confirmErase()
        XCTAssertEqual(api.puts.count, 1, "fixture: only the seed's own sync so far")
        preferences.homeLocation = SavedLocation(name: "Abu Dhabi", lat: 24.45, lon: 54.38)

        let outcome = await registration.requestEnable()
        await registration.awaitPendingOperations()

        XCTAssertEqual(outcome, .enabled)
        XCTAssertEqual(api.puts.count, 1, "nothing is sent before a token arrives for the new install")
        registration.updateAPNsToken("ddeeff11")
        await registration.awaitPendingOperations()
        XCTAssertEqual(api.puts.count, 2)
        XCTAssertEqual(api.puts.last?.deviceId, registration.installId)
        XCTAssertEqual(api.puts.last?.body.apnsToken, "ddeeff11")
    }

    func testNoDevicePutIsSentDuringOrAfterTheWipe() async throws {
        let registration = try await seedEverything()
        let flow = makeFlow(registration)
        // A PUT already on the wire when the user confirms…
        api.putDelayNanoseconds = 50_000_000
        store.add(padel())
        try await waitUntil { self.api.putAttempts >= 2 }

        await flow.confirmErase()
        // …lands before the erase, and nothing after it may send one: a
        // token receipt, an Activity edit, a home pick, a launch.
        registration.updateAPNsToken("aabbcc00")
        registration.updateAPNsToken("ddeeff11")
        store.add(liveCycling())
        preferences.homeLocation = SavedLocation(name: "Abu Dhabi", lat: 24.45, lon: 54.38)
        registration.appDidLaunch()
        await registration.awaitPendingOperations()

        XCTAssertEqual(api.log, ["put", "put", "erase"], "the in-flight PUT drains first; none follows")
        XCTAssertTrue(api.deletes.isEmpty)
    }

    func testATriggerWhileTheEraseIsInFlightSendsNoPut() async throws {
        let registration = try await seedEverything()
        let flow = makeFlow(registration)
        api.holdsErase = true

        let erase = Task { await flow.confirmErase() }
        try await waitUntil { self.api.isHoldingErase }
        registration.updateAPNsToken("ddeeff11")
        store.add(padel())
        await Task.yield()
        api.releaseHeldErase()
        await erase.value
        await registration.awaitPendingOperations()

        XCTAssertEqual(api.log, ["put", "erase"])
    }

    func testStopsPushSyncLocallyBeforeTheEraseIsSent() async throws {
        let registration = try await seedEverything()
        let flow = makeFlow(registration)
        api.holdsErase = true

        let erase = Task { await flow.confirmErase() }
        try await waitUntil { self.api.isHoldingErase }

        XCTAssertEqual(unregisterCalls, 1, "unregistered for remote notifications before the call")
        XCTAssertTrue(registration.isEnabled, "the switch does not flip while the call runs")
        api.releaseHeldErase()
        await erase.value
    }

    // MARK: the success alert

    /// What the phone held at the instant the success alert was raised.
    private struct StateWhenTheSuccessAlertRose {
        let activitiesWereEmpty: Bool
        let homeLocationWasCleared: Bool
        let storedInstallId: String?
    }

    func testTheSuccessAlertRisesOnlyAfterTheWipeHasFinished() async throws {
        let registration = try await seedEverything()
        let oldInstallId = registration.installId
        let flow = makeFlow(registration)
        var stateWhenTheSuccessAlertRose: [StateWhenTheSuccessAlertRose] = []
        flow.$isSuccessPresented
            .dropFirst()
            .filter { $0 }
            .sink { [store, preferences, keychain] _ in
                stateWhenTheSuccessAlertRose.append(StateWhenTheSuccessAlertRose(
                    activitiesWereEmpty: store?.activities.isEmpty == true,
                    homeLocationWasCleared: preferences?.homeLocation == nil,
                    storedInstallId: keychain?.storage[DeviceRegistration.installIdKey]))
            }
            .store(in: &cancellables)
        api.holdsErase = true

        let erase = Task { await flow.confirmErase() }
        try await waitUntil { self.api.isHoldingErase }
        XCTAssertFalse(flow.isSuccessPresented, "not while the server has not answered")
        api.releaseHeldErase()
        await erase.value

        XCTAssertTrue(flow.isSuccessPresented, "the server's 204 and the finished wipe raise it")
        XCTAssertFalse(flow.isFailurePresented)
        XCTAssertEqual(stateWhenTheSuccessAlertRose.count, 1, "raised once")
        let state = try XCTUnwrap(stateWhenTheSuccessAlertRose.first)
        XCTAssertTrue(state.activitiesWereEmpty, "the stores were already empty when it rose")
        XCTAssertTrue(state.homeLocationWasCleared)
        let installIdWhenItRose = try XCTUnwrap(state.storedInstallId)
        XCTAssertNotEqual(installIdWhenItRose, oldInstallId, "the new install id was already stored")
        XCTAssertEqual(installIdWhenItRose, registration.installId)
    }

    func testCancelNeverRaisesTheSuccessAlert() async throws {
        let registration = try await seedEverything()
        let flow = makeFlow(registration)

        flow.askToErase()
        flow.cancelErase()
        await registration.awaitPendingOperations()
        // An erase wrongly started from Cancel in its own Task is not tracked
        // by the registration, so give it time to finish before asserting.
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertFalse(flow.isSuccessPresented)
        XCTAssertTrue(api.erases.isEmpty, "Cancel never reaches the erase route")
    }

    // MARK: failure — nothing deleted, push state restored, no retry

    private static let nothingDeletedMessage = "Check your connection and try again. Nothing was deleted."
    private static let unconfirmedMessage = "Time it couldn't confirm the deletion. Check your connection and try again."

    private func assertFailureKeepsEverything(_ error: Error, showing expectedMessage: String,
                                              file: StaticString = #filePath, line: UInt = #line) async throws {
        let registration = try await seedEverything()
        let flow = makeFlow(registration)
        api.eraseError = error
        let defaultsBefore = NSDictionary(dictionary: storedDefaults)
        let keychainBefore = keychain.storage
        let installIdBefore = registration.installId
        let cacheBefore = try sortedKeysEncoder.encode(XCTUnwrap(forecastCache.entry(for: "25.08,55.14")))
        let registerCallsBefore = registerCalls

        await flow.confirmErase()
        await registration.awaitPendingOperations()

        XCTAssertFalse(flow.hasErased, file: file, line: line)
        XCTAssertFalse(flow.isSuccessPresented, "a failure never shows the success alert", file: file, line: line)
        XCTAssertTrue(flow.isFailurePresented, "the failure alert shows", file: file, line: line)
        XCTAssertEqual(flow.failureMessage, expectedMessage, file: file, line: line)
        XCTAssertEqual(NSDictionary(dictionary: storedDefaults), defaultsBefore,
                       "storage is byte-identical", file: file, line: line)
        XCTAssertEqual(keychain.storage, keychainBefore, file: file, line: line)
        XCTAssertEqual(registration.installId, installIdBefore, file: file, line: line)
        XCTAssertEqual(try sortedKeysEncoder.encode(XCTUnwrap(forecastCache.entry(for: "25.08,55.14"))), cacheBefore,
                       "the saved forecast is untouched", file: file, line: line)
        XCTAssertEqual(store.activities.map(\.id), ["cycling", "running"], file: file, line: line)
        XCTAssertTrue(registration.isEnabled, "push stays on", file: file, line: line)
        XCTAssertEqual(registerCalls, registerCallsBefore + 1,
                       "re-registered for remote notifications after the unregister", file: file, line: line)
        XCTAssertEqual(api.erases.count, 1, "no automatic retry", file: file, line: line)
        XCTAssertFalse(flow.isErasing, "the row is usable again", file: file, line: line)

        // Restored exactly: the unchanged fresh token is still deduped, and
        // a real change still syncs under the same id.
        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()
        XCTAssertEqual(api.puts.count, 1, "the dedupe keys survived", file: file, line: line)
        store.add(padel())
        await registration.awaitPendingOperations()
        XCTAssertEqual(api.puts.count, 2, "sync resumed", file: file, line: line)
        XCTAssertEqual(api.puts.last?.deviceId, installIdBefore, file: file, line: line)
        XCTAssertEqual(api.erases.count, 1, file: file, line: line)
    }

    func testAProvenFailureDeletesNothingAndSaysNothingWasDeleted() async throws {
        // Offline, or any answer but a 204 (429, 5xx, a captive portal's 200).
        try await assertFailureKeepsEverything(DataEraseError.provenNotErased,
                                               showing: Self.nothingDeletedMessage)
    }

    func testAnUnconfirmedFailureDeletesNothingAndSaysItCouldNotConfirm() async throws {
        // A timeout or a dropped connection: the server may have erased.
        try await assertFailureKeepsEverything(DataEraseError.unconfirmed,
                                               showing: Self.unconfirmedMessage)
    }

    func testAnUnclassifiedOfflineErrorNeverClaimsNothingWasDeleted() async throws {
        // Only the client can prove the request never landed; a bare error
        // that merely looks like "offline" gets the safe wording.
        try await assertFailureKeepsEverything(URLError(.notConnectedToInternet),
                                               showing: Self.unconfirmedMessage)
    }

    func testAnUnrelatedErrorNeverClaimsNothingWasDeleted() async throws {
        try await assertFailureKeepsEverything(CocoaError(.fileReadUnknown),
                                               showing: Self.unconfirmedMessage)
    }

    /// Through the real client over a stubbed network: each way the call
    /// can fail, and the message the alert shows for it.
    func testEachRealFailureShowsTheRightMessage() async throws {
        let transportCases: [(code: URLError.Code, message: String)] = [
            (.notConnectedToInternet, Self.nothingDeletedMessage),
            (.cannotFindHost, Self.nothingDeletedMessage),
            (.cannotConnectToHost, Self.nothingDeletedMessage),
            (.timedOut, Self.unconfirmedMessage),
            (.networkConnectionLost, Self.unconfirmedMessage),
        ]
        for transportCase in transportCases {
            FailingURLProtocol.failureCode = transportCase.code
            let message = try await failureMessage(eraseAPI: DevicesClient(session: FailingURLProtocol.session()))
            XCTAssertEqual(message, transportCase.message, "URLError \(transportCase.code.rawValue)")
        }

        let answerCases: [(status: Int, body: String)] = [
            (429, #"{"errors":[{"message":"Too many requests — try again shortly"}]}"#),
            (500, #"{"errors":[{"message":"Internal server error"}]}"#),
        ]
        for answerCase in answerCases {
            StubURLProtocol.statusCode = answerCase.status
            StubURLProtocol.body = Data(answerCase.body.utf8)
            let message = try await failureMessage(eraseAPI: DevicesClient(session: StubURLProtocol.session()))
            XCTAssertEqual(message, Self.nothingDeletedMessage, "HTTP \(answerCase.status)")
        }
    }

    /// One failing erase on a freshly seeded install (storage and fakes
    /// reset first, so the table's rows never see each other's state);
    /// returns the alert's message.
    private func failureMessage(eraseAPI: DeviceDataErasing) async throws -> String {
        defaults.removePersistentDomain(forName: suiteName)
        preferences = PreferencesStore(defaults: defaults)
        passedDays = PassedDayStore(defaults: defaults)
        keychain = FakeKeychain()
        api = FakeDevicesAPI()
        let registration = try await seedEverything()
        let flow = makeFlow(registration, eraseAPI: eraseAPI)

        await flow.confirmErase()
        await registration.awaitPendingOperations()

        XCTAssertTrue(flow.isFailurePresented)
        XCTAssertFalse(flow.isSuccessPresented, "a failure never shows the success alert")
        XCTAssertEqual(store.activities.map(\.id), ["cycling", "running"], "nothing was deleted")
        return flow.failureMessage
    }

    func testAChangeMadeWhileAFailedEraseRanIsSyncedAfterwards() async throws {
        let registration = try await seedEverything()
        let flow = makeFlow(registration)
        api.eraseError = DataEraseError.provenNotErased
        api.holdsErase = true

        let erase = Task { await flow.confirmErase() }
        try await waitUntil { self.api.isHoldingErase }
        store.add(padel())
        api.releaseHeldErase()
        await erase.value
        // No token receipt here: the failed erase itself must send the
        // change it held, without waiting for anything else to flush it.
        await registration.awaitPendingOperations()

        XCTAssertEqual(api.log, ["put", "erase", "put"], "held during the call, sent once it failed")
        XCTAssertEqual(api.puts.last?.body.activities.map(\.id), ["cycling", "padel"])
    }

    // MARK: confirmation and the row

    func testCancelDoesNothingAndSendsNothing() async throws {
        let registration = try await seedEverything()
        let flow = makeFlow(registration)
        let defaultsBefore = NSDictionary(dictionary: storedDefaults)

        flow.askToErase()
        XCTAssertTrue(flow.isConfirmationPresented, "the row asks first")
        flow.cancelErase()
        await registration.awaitPendingOperations()
        // An erase wrongly started from Cancel in its own Task would not be
        // tracked by the registration: give such a task time to run (and
        // reach the fake) before asserting nothing was sent.
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertFalse(flow.isConfirmationPresented)
        XCTAssertTrue(api.erases.isEmpty, "nothing is sent")
        XCTAssertEqual(api.log, ["put"])
        XCTAssertEqual(unregisterCalls, 0, "push sync is never stopped")
        XCTAssertEqual(NSDictionary(dictionary: storedDefaults), defaultsBefore)
        XCTAssertFalse(flow.hasErased)
    }

    func testTheRowIsDisabledWhileTheCallIsInFlight() async throws {
        let registration = try await seedEverything()
        let flow = makeFlow(registration)
        api.holdsErase = true
        XCTAssertFalse(flow.isErasing)

        let erase = Task { await flow.confirmErase() }
        try await waitUntil { self.api.isHoldingErase }

        XCTAssertTrue(flow.isErasing, "the row is disabled during the call")
        flow.askToErase()
        XCTAssertFalse(flow.isConfirmationPresented, "it cannot be asked again mid-call")
        await flow.confirmErase()
        XCTAssertEqual(api.erases.count, 1, "a second confirm sends nothing")

        api.releaseHeldErase()
        await erase.value
        XCTAssertFalse(flow.isErasing)
        XCTAssertTrue(flow.hasErased)
    }
}
