import XCTest
import CoreLocation
@testable import TimeIt

// MARK: - Fakes

final class FakeKeychain: KeychainStoring {
    private(set) var storage: [String: String] = [:]
    private(set) var writeCount = 0

    func read(key: String) -> String? {
        storage[key]
    }

    func write(key: String, value: String) {
        storage[key] = value
        writeCount += 1
    }
}

final class FakeDevicesAPI: DeviceSnapshotSending, DeviceDataErasing {
    private(set) var puts: [(deviceId: String, body: DeviceSnapshotBody)] = []
    private(set) var deletes: [String] = []
    /// The install ids the erase route was called with, in call order.
    private(set) var erases: [String] = []
    /// Arrival order across every route — pins request serialization.
    private(set) var log: [String] = []
    var putError: Error?
    var deleteError: Error?
    var eraseError: Error?
    /// Simulates a slow in-flight PUT (the disable-race window).
    var putDelayNanoseconds: UInt64 = 0
    /// PUTs that have started (counted on entry, before the delay) — a test
    /// waits on it to know a PUT is really on the wire.
    private(set) var putAttempts = 0
    /// When true, the NEXT erase call is recorded and then held until
    /// `releaseHeldErase()` — the "request in flight" window, without a
    /// sleep. Only that one call is held: a second or retried erase returns
    /// at once, so a test asserting "exactly one erase" fails by assertion
    /// instead of hanging on a call nobody releases.
    var holdsErase = false
    private var heldEraseContinuation: CheckedContinuation<Void, Never>?

    func putSnapshot(deviceId: String, body: DeviceSnapshotBody) async throws {
        putAttempts += 1
        if putDelayNanoseconds > 0 {
            // Throws when the task is cancelled, like URLSession does — a
            // cancelled PUT never reaches the record.
            try await Task.sleep(nanoseconds: putDelayNanoseconds)
        }
        if let putError { throw putError }
        puts.append((deviceId, body))
        log.append("put")
    }

    func deleteDevice(deviceId: String) async throws {
        if let deleteError { throw deleteError }
        deletes.append(deviceId)
        log.append("delete")
    }

    func eraseDeviceData(deviceId: String) async throws {
        erases.append(deviceId)
        log.append("erase")
        if holdsErase {
            holdsErase = false
            await withCheckedContinuation { continuation in
                heldEraseContinuation = continuation
            }
        }
        if let eraseError { throw eraseError }
    }

    var isHoldingErase: Bool { heldEraseContinuation != nil }

    func releaseHeldErase() {
        heldEraseContinuation?.resume()
        heldEraseContinuation = nil
    }
}

final class FakePushAuthorizer: NotificationAuthorizing {
    var grants = true
    private(set) var requestCount = 0

    func requestAuthorization() async -> Bool {
        requestCount += 1
        return grants
    }
}

// MARK: - Tests

/// DeviceRegistration: Keychain install UUID, full-snapshot upsert (dormant
/// exclusion, home-else-GPS), toggle-gated re-upserts, DELETE on opt-out.
@MainActor
final class DeviceRegistrationTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!
    private var preferences: PreferencesStore!
    private var store: ActivityStore!
    private var keychain: FakeKeychain!
    private var api: FakeDevicesAPI!
    private var authorizer: FakePushAuthorizer!
    private var location: FakeLocationProvider!
    private var registerCalls = 0
    private var nowDate = Date(timeIntervalSince1970: 1_755_400_000)

    override func setUp() {
        super.setUp()
        suiteName = "DeviceRegistrationTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        preferences = PreferencesStore(defaults: defaults)
        keychain = FakeKeychain()
        api = FakeDevicesAPI()
        authorizer = FakePushAuthorizer()
        location = FakeLocationProvider()
        registerCalls = 0
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    // MARK: fixtures — one live, one dormant, one nocturnal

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

    private func nocturnalStargazing() -> AuthoredActivity {
        AuthoredActivity(id: "stargazing", label: "Stargazing", iconSymbol: "sparkles",
                         templateOrigin: nil, displayMetrics: ["temp", "cloudCover"],
                         thresholds: ["cloudCover": Threshold(max: 20, required: true)],
                         window: WindowSpec(startHour: 22, endHour: 4))
    }

    private func seedStore(_ seeds: [AuthoredActivity]? = nil) {
        store = ActivityStore(defaults: defaults,
                              seeds: seeds ?? [liveCycling(), dormantRunning(), nocturnalStargazing()])
    }

    private func makeRegistration(enabled: Bool = true) -> DeviceRegistration {
        if store == nil { seedStore() }
        if enabled {
            defaults.set(true, forKey: DeviceRegistration.enabledKey)
        }
        return DeviceRegistration(api: api,
                                  keychain: keychain,
                                  store: store,
                                  preferences: preferences,
                                  locationProvider: location,
                                  authorizer: authorizer,
                                  registerForRemoteNotifications: { [weak self] in self?.registerCalls += 1 },
                                  defaults: defaults,
                                  now: { [nowDate] in nowDate })
    }

    // MARK: Keychain seam (ADR-0001)

    func testMintsInstallIdOnceAndPersistsItToTheKeychain() {
        let registration = makeRegistration()

        XCTAssertFalse(registration.installId.isEmpty)
        XCTAssertEqual(keychain.storage[DeviceRegistration.installIdKey], registration.installId)
        XCTAssertEqual(keychain.writeCount, 1)
    }

    func testSecondInstanceReusesTheKeychainInstallId() {
        let first = makeRegistration()
        let second = makeRegistration()

        XCTAssertEqual(second.installId, first.installId)
        XCTAssertEqual(keychain.writeCount, 1, "the id is minted exactly once")
    }

    // MARK: snapshot body

    func testTokenReceiptUpsertsFullSnapshotExcludingDormantWithNocturnalPassthrough() async {
        preferences.homeLocation = SavedLocation(name: "Dubai Marina", lat: 25.08, lon: 55.14)
        let registration = makeRegistration()

        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()

        XCTAssertEqual(api.puts.count, 1)
        let put = api.puts[0]
        XCTAssertEqual(put.deviceId, registration.installId)
        XCTAssertEqual(put.body.apnsToken, "aabbcc00")
        XCTAssertEqual(put.body.home, DeviceSnapshotBody.Home(lat: 25.08, lon: 55.14))
        XCTAssertEqual(put.body.activities.map(\.id), ["cycling", "stargazing"],
                       "the dormant Activity is excluded, exactly as from the rating POST")
        XCTAssertEqual(put.body.activities.last?.window, WindowSpec(startHour: 22, endHour: 4),
                       "the authored nocturnal wrap goes over the wire — the jobs read it for tonight copy")
    }

    func testSnapshotUsesGpsFixWhenNoHomeIsSet() async {
        location.location = CLLocation(latitude: 25.2048, longitude: 55.2708)
        let registration = makeRegistration()

        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()

        XCTAssertEqual(api.puts.count, 1)
        XCTAssertEqual(api.puts[0].body.home, DeviceSnapshotBody.Home(lat: 25.2048, lon: 55.2708))
    }

    func testSnapshotNeverFallsBackToTheLastResolvedCache() async {
        preferences.lastResolvedLocation = SavedLocation(name: "Cached", lat: 1, lon: 2)
        let registration = makeRegistration()

        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()

        XCTAssertTrue(api.puts.isEmpty,
                      "ADR-0006: no fallback-location push — without home or GPS there is no upsert")
    }

    func testTokenReceiptWhileDisabledSendsNothing() async {
        preferences.homeLocation = SavedLocation(name: "Home", lat: 25, lon: 55)
        let registration = makeRegistration(enabled: false)

        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()

        XCTAssertTrue(api.puts.isEmpty)
    }

    // MARK: re-upsert triggers — only while the toggle is on

    func testStoreMutationReUpsertsTheSnapshot() async {
        preferences.homeLocation = SavedLocation(name: "Home", lat: 25, lon: 55)
        let registration = makeRegistration()
        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()

        var padel = liveCycling()
        padel = AuthoredActivity(id: "padel", label: "Padel", iconSymbol: "tennis.racket",
                                 templateOrigin: nil, displayMetrics: padel.displayMetrics,
                                 thresholds: padel.thresholds, window: padel.window)
        store.add(padel)
        await registration.awaitPendingOperations()

        XCTAssertEqual(api.puts.count, 2)
        XCTAssertEqual(api.puts.last?.body.activities.map(\.id), ["cycling", "stargazing", "padel"])
    }

    func testRenamingAnActivityReSendsTheSnapshotWithTheNewName() async {
        preferences.homeLocation = SavedLocation(name: "Home", lat: 25, lon: 55)
        let registration = makeRegistration()
        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()
        XCTAssertEqual(api.puts.count, 1)

        store.rename(id: "cycling", to: "  road cycling ")
        await registration.awaitPendingOperations()

        XCTAssertEqual(api.puts.count, 2, "a rename re-sends the snapshot")
        XCTAssertEqual(api.puts.last?.body.activities.first { $0.id == "cycling" }?.label, "Road cycling",
                       "notifications are built from the sent name: trimmed, first letter capitalised")
    }

    func testHomeLocationChangeReUpsertsTheSnapshot() async {
        preferences.homeLocation = SavedLocation(name: "Home", lat: 25, lon: 55)
        let registration = makeRegistration()
        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()

        preferences.homeLocation = SavedLocation(name: "Abu Dhabi", lat: 24.45, lon: 54.38)
        await registration.awaitPendingOperations()

        XCTAssertEqual(api.puts.count, 2)
        XCTAssertEqual(api.puts.last?.body.home, DeviceSnapshotBody.Home(lat: 24.45, lon: 54.38))
    }

    func testTokenRefreshReUpsertsWithTheNewToken() async {
        preferences.homeLocation = SavedLocation(name: "Home", lat: 25, lon: 55)
        let registration = makeRegistration()
        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()

        registration.updateAPNsToken("ddeeff11")
        await registration.awaitPendingOperations()

        XCTAssertEqual(api.puts.count, 2)
        XCTAssertEqual(api.puts.last?.body.apnsToken, "ddeeff11")
    }

    func testUnchangedTokenReceiptDoesNotReUpsertWhenFresh() async {
        preferences.homeLocation = SavedLocation(name: "Home", lat: 25, lon: 55)
        let registration = makeRegistration()
        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()

        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()

        XCTAssertEqual(api.puts.count, 1,
                       "every launch re-registers; an unchanged fresh token must not spam the server")
    }

    func testStoreMutationWhileDisabledSendsNothing() async {
        preferences.homeLocation = SavedLocation(name: "Home", lat: 25, lon: 55)
        let registration = makeRegistration(enabled: false)

        registration.updateAPNsToken("aabbcc00")
        store.add(AuthoredActivity(id: "padel", label: "Padel", iconSymbol: "tennis.racket",
                                   templateOrigin: nil, displayMetrics: ["temp"],
                                   thresholds: [:], window: WindowSpec(startHour: 6, endHour: 9)))
        await registration.awaitPendingOperations()

        XCTAssertTrue(api.puts.isEmpty)
    }

    func testDisableSerializesBehindAnInFlightUpsert() async {
        preferences.homeLocation = SavedLocation(name: "Home", lat: 25, lon: 55)
        let registration = makeRegistration(enabled: true)
        api.putDelayNanoseconds = 100_000_000

        registration.updateAPNsToken("aabbcc00")
        await Task.yield()
        await registration.disable()

        XCTAssertEqual(api.log, ["put", "delete"],
                       "a slow PUT landing after the DELETE would resurrect the opted-out row")
        XCTAssertNil(defaults.string(forKey: DeviceRegistration.lastSentTokenKey),
                     "the in-flight PUT's bookkeeping must not survive the opt-out")
    }

    func testAuthorizedButFixlessEnableWarmsAFixAndCompletesWhenItLands() async {
        location.authorizationStatus = .authorizedWhenInUse
        let registration = makeRegistration(enabled: false)

        let outcome = await registration.requestEnable()
        XCTAssertEqual(outcome, .needsLocation)

        registration.warmLocationFixIfAuthorized()
        XCTAssertTrue(location.requestLocationCalled,
                      "already-authorized-but-fixless warms a fix (the #5c CTA rule)")

        location.location = CLLocation(latitude: 25.2, longitude: 55.3)
        await registration.awaitPendingOperations()
        XCTAssertTrue(registration.isEnabled, "the landed fix completes the pending opt-in")
    }

    func testDeletingTheLastLiveActivityUpsertsAnEmptySnapshot() async {
        preferences.homeLocation = SavedLocation(name: "Home", lat: 25, lon: 55)
        seedStore([liveCycling()])
        let registration = makeRegistration()
        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()

        store.delete(id: "cycling")
        await registration.awaitPendingOperations()

        XCTAssertGreaterThan(api.puts.count, 1)
        XCTAssertEqual(api.puts.last?.body.activities.count, 0,
                       "a dormant registration keeps the server copy fresh rather than stale")
    }

    func testFailedUpsertRetriesOnTheNextTrigger() async {
        preferences.homeLocation = SavedLocation(name: "Home", lat: 25, lon: 55)
        let registration = makeRegistration()
        api.putError = APIError.providerUnavailable
        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()
        XCTAssertTrue(api.puts.isEmpty)

        api.putError = nil
        preferences.homeLocation = SavedLocation(name: "Moved", lat: 24, lon: 54)
        await registration.awaitPendingOperations()

        XCTAssertEqual(api.puts.count, 1, "no bespoke queue — the next trigger is the retry")
    }

    // MARK: opt-out

    func testDisableDeletesTheDeviceRowAndKeepsTheKeychainId() async {
        preferences.homeLocation = SavedLocation(name: "Home", lat: 25, lon: 55)
        let registration = makeRegistration()
        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()

        await registration.disable()

        XCTAssertEqual(api.deletes, [registration.installId])
        XCTAssertFalse(registration.isEnabled)
        XCTAssertEqual(keychain.storage[DeviceRegistration.installIdKey], registration.installId,
                       "opt-out keeps the Keychain ID — re-enabling reuses the same device row")

        store.add(AuthoredActivity(id: "padel", label: "Padel", iconSymbol: "tennis.racket",
                                   templateOrigin: nil, displayMetrics: ["temp"],
                                   thresholds: [:], window: WindowSpec(startHour: 6, endHour: 9)))
        await registration.awaitPendingOperations()
        XCTAssertEqual(api.puts.count, 1, "no re-upserts after opt-out")
    }

    // MARK: opt-in flow

    func testRequestEnableWithRealLocationAndGrantRegistersAndEnables() async {
        preferences.homeLocation = SavedLocation(name: "Home", lat: 25, lon: 55)
        let registration = makeRegistration(enabled: false)

        let outcome = await registration.requestEnable()

        XCTAssertEqual(outcome, .enabled)
        XCTAssertEqual(authorizer.requestCount, 1)
        XCTAssertEqual(registerCalls, 1)
        XCTAssertTrue(registration.isEnabled)
        XCTAssertTrue(defaults.bool(forKey: DeviceRegistration.enabledKey),
                      "the opt-in survives relaunch")

        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()
        XCTAssertEqual(api.puts.count, 1, "the token receipt completes the registration")
    }

    func testRequestEnableDeniedStaysDisabled() async {
        preferences.homeLocation = SavedLocation(name: "Home", lat: 25, lon: 55)
        authorizer.grants = false
        let registration = makeRegistration(enabled: false)

        let outcome = await registration.requestEnable()

        XCTAssertEqual(outcome, .authorizationDenied)
        XCTAssertEqual(registerCalls, 0)
        XCTAssertFalse(registration.isEnabled)
    }

    func testRequestEnableWithoutRealLocationNeedsLocationAndDoesNotPrompt() async {
        preferences.lastResolvedLocation = SavedLocation(name: "Cached", lat: 1, lon: 2)
        let registration = makeRegistration(enabled: false)

        let outcome = await registration.requestEnable()

        XCTAssertEqual(outcome, .needsLocation)
        XCTAssertEqual(authorizer.requestCount, 0,
                       "the #5c onboarding comes FIRST — no permission prompt without a location")
        XCTAssertFalse(registration.isEnabled)
    }

    func testPendingEnableCompletesWhenAHomeIsPicked() async {
        let registration = makeRegistration(enabled: false)
        _ = await registration.requestEnable()

        preferences.homeLocation = SavedLocation(name: "Picked", lat: 25, lon: 55)
        await registration.awaitPendingOperations()

        XCTAssertTrue(registration.isEnabled,
                      "the city-picker save completes the pending opt-in")
        XCTAssertEqual(registerCalls, 1)
    }

    func testPendingEnableCompletesWhenAGpsFixLands() async {
        let registration = makeRegistration(enabled: false)
        _ = await registration.requestEnable()

        location.location = CLLocation(latitude: 25.2, longitude: 55.3)
        await registration.awaitPendingOperations()

        XCTAssertTrue(registration.isEnabled,
                      "granting location completes the pending opt-in")
    }

    func testCancelPendingEnableStopsTheContinuation() async {
        let registration = makeRegistration(enabled: false)
        _ = await registration.requestEnable()

        registration.cancelPendingEnable()
        preferences.homeLocation = SavedLocation(name: "Picked", lat: 25, lon: 55)
        await registration.awaitPendingOperations()

        XCTAssertFalse(registration.isEnabled,
                       "dismissing the picker without saving abandons the opt-in")
    }

    func testReEnableAfterDisableUpsertsEvenWithUnchangedFreshToken() async {
        preferences.homeLocation = SavedLocation(name: "Home", lat: 25, lon: 55)
        let registration = makeRegistration(enabled: true)
        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()
        await registration.disable()

        _ = await registration.requestEnable()
        await registration.awaitPendingOperations()
        XCTAssertEqual(api.puts.count, 2,
                       "re-enabling must restore the token to the deactivated row even when nothing else changed")

        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()
        XCTAssertEqual(api.puts.count, 2,
                       "the later unchanged-token receipt dedupes against the re-enable upsert")
    }

    // MARK: app launch — token refresh + launch-if-stale

    func testAppDidLaunchWhileEnabledReRegistersForRemoteNotifications() {
        let registration = makeRegistration(enabled: true)
        registration.appDidLaunch()
        XCTAssertEqual(registerCalls, 1)
    }

    func testAppDidLaunchWhileDisabledDoesNotRegister() {
        let registration = makeRegistration(enabled: false)
        registration.appDidLaunch()
        XCTAssertEqual(registerCalls, 0)
    }

    func testStaleUnchangedTokenReceiptReUpserts() async {
        preferences.homeLocation = SavedLocation(name: "Home", lat: 25, lon: 55)
        defaults.set("aabbcc00", forKey: DeviceRegistration.lastSentTokenKey)
        defaults.set(nowDate.addingTimeInterval(-25 * 60 * 60),
                     forKey: DeviceRegistration.lastUpsertAtKey)
        let registration = makeRegistration(enabled: true)

        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()

        XCTAssertEqual(api.puts.count, 1, "app-launch-if-stale: a day-old snapshot refreshes")
    }

    func testMutationBeforeTokenReceiptUpsertsOnceTheTokenArrives() async {
        preferences.homeLocation = SavedLocation(name: "Home", lat: 25, lon: 55)
        defaults.set("aabbcc00", forKey: DeviceRegistration.lastSentTokenKey)
        defaults.set(nowDate, forKey: DeviceRegistration.lastUpsertAtKey)
        let registration = makeRegistration(enabled: true)

        store.add(AuthoredActivity(id: "padel", label: "Padel", iconSymbol: "tennis.racket",
                                   templateOrigin: nil, displayMetrics: ["temp"],
                                   thresholds: [:], window: WindowSpec(startHour: 6, endHour: 9)))
        await registration.awaitPendingOperations()
        XCTAssertTrue(api.puts.isEmpty, "no token yet — nothing to send")

        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()

        XCTAssertEqual(api.puts.count, 1,
                       "the launch-time edit must not be lost to the fresh-token dedupe")
        XCTAssertEqual(api.puts.last?.body.activities.map(\.id), ["cycling", "stargazing", "padel"])
    }

    func testReEnableCancelsAPendingOptOutDelete() async {
        preferences.homeLocation = SavedLocation(name: "Home", lat: 25, lon: 55)
        let registration = makeRegistration(enabled: true)
        api.deleteError = APIError.providerUnavailable
        await registration.disable()
        api.deleteError = nil

        _ = await registration.requestEnable()
        XCTAssertFalse(defaults.bool(forKey: DeviceRegistration.pendingDeleteKey),
                       "a successful re-enable cancels the pending opt-out")

        let relaunched = makeRegistration(enabled: false)
        XCTAssertTrue(relaunched.isEnabled, "the re-enable survived the relaunch")
        relaunched.appDidLaunch()
        await relaunched.awaitPendingOperations()
        XCTAssertTrue(api.deletes.isEmpty, "no stale DELETE against a live registration")
    }

    func testLaunchDeleteRetryNeverFiresWhileEnabled() async {
        preferences.homeLocation = SavedLocation(name: "Home", lat: 25, lon: 55)
        defaults.set(true, forKey: DeviceRegistration.pendingDeleteKey)
        let registration = makeRegistration(enabled: true)

        registration.appDidLaunch()
        await registration.awaitPendingOperations()

        XCTAssertTrue(api.deletes.isEmpty,
                      "a pending opt-out never outranks a live registration")
    }

    func testFailedDeleteRetriesOnNextLaunch() async {
        preferences.homeLocation = SavedLocation(name: "Home", lat: 25, lon: 55)
        let registration = makeRegistration(enabled: true)
        api.deleteError = APIError.providerUnavailable
        await registration.disable()
        XCTAssertTrue(api.deletes.isEmpty)

        api.deleteError = nil
        let relaunched = makeRegistration(enabled: false)
        relaunched.appDidLaunch()
        await relaunched.awaitPendingOperations()

        XCTAssertEqual(api.deletes, [registration.installId],
                       "an opted-out user must not keep receiving pushes")
        XCTAssertFalse(defaults.bool(forKey: DeviceRegistration.pendingDeleteKey))
    }

    // MARK: build-10 purge — one empty snapshot for an opted-in device

    /// A previous build's state: activities stored, opted in, token sent and
    /// fresh — the dedupe that would normally send nothing on receipt.
    private func persistPreviousBuild(enabled: Bool) {
        defaults.set(try! JSONEncoder().encode([liveCycling(), nocturnalStargazing()]),
                     forKey: ActivityStore.storageKey)
        defaults.set(enabled, forKey: DeviceRegistration.enabledKey)
        defaults.set("aabbcc00", forKey: DeviceRegistration.lastSentTokenKey)
        defaults.set(nowDate, forKey: DeviceRegistration.lastUpsertAtKey)
        preferences.homeLocation = SavedLocation(name: "Dubai Marina", lat: 25.08, lon: 55.14)
    }

    /// One app launch: the shared store's purge switch, then registration.
    private func launch() -> DeviceRegistration {
        store = ActivityStore(defaults: defaults, purgesForBuild10: true)
        return makeRegistration(enabled: false)
    }

    func testBuild10PurgeSendsExactlyOneEmptySnapshotWhenOptedIn() async {
        persistPreviousBuild(enabled: true)

        let registration = launch()
        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()

        XCTAssertTrue(store.activities.isEmpty)
        XCTAssertEqual(api.puts.count, 1, "one PUT although the token is unchanged and fresh")
        XCTAssertEqual(api.puts.first?.body.activities.count, 0, "the server snapshot goes dormant")
        XCTAssertTrue(api.deletes.isEmpty, "the device is never deleted (ADR-0010)")
    }

    func testBuild10PurgeOwesNothingOnTheSecondLaunch() async {
        persistPreviousBuild(enabled: true)
        let first = launch()
        first.updateAPNsToken("aabbcc00")
        await first.awaitPendingOperations()

        let second = launch()
        second.updateAPNsToken("aabbcc00")
        await second.awaitPendingOperations()

        XCTAssertEqual(api.puts.count, 1, "a second launch does nothing")
    }

    func testBuild10PurgeSendsNothingWhenNotOptedIn() async {
        persistPreviousBuild(enabled: false)

        let registration = launch()
        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()

        XCTAssertTrue(store.activities.isEmpty, "the purge itself still runs")
        XCTAssertTrue(api.puts.isEmpty)
    }

    // MARK: a stored list that no longer decodes

    func testACorruptStoredListLeavesStorageByteIdenticalAndSendsNoDevicePut() async {
        let raw = Data(#"[{"id":"cycling","label":"Cycling","unknownShape":"#.utf8)
        defaults.set(raw, forKey: ActivityStore.storageKey)
        defaults.set(true, forKey: ActivityStore.build10PurgeKey)  // an install past build 10
        defaults.set(true, forKey: DeviceRegistration.enabledKey)
        preferences.homeLocation = SavedLocation(name: "Dubai Marina", lat: 25.08, lon: 55.14)
        // No lastSentToken / lastUpsertAt: the token receipt would normally upsert.

        let registration = launch()
        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()

        XCTAssertTrue(store.activities.isEmpty)
        XCTAssertEqual(defaults.data(forKey: ActivityStore.storageKey), raw, "storage is byte-identical")
        XCTAssertTrue(api.puts.isEmpty, "a failed decode never sends an empty snapshot")
        XCTAssertTrue(api.deletes.isEmpty)
    }

    func testAnEditAfterAFailedDecodeUpsertsTheNewList() async {
        defaults.set(Data("not json".utf8), forKey: ActivityStore.storageKey)
        defaults.set(true, forKey: ActivityStore.build10PurgeKey)
        defaults.set(true, forKey: DeviceRegistration.enabledKey)
        preferences.homeLocation = SavedLocation(name: "Dubai Marina", lat: 25.08, lon: 55.14)
        let registration = launch()
        registration.updateAPNsToken("aabbcc00")
        await registration.awaitPendingOperations()

        store.add(liveCycling())
        await registration.awaitPendingOperations()

        XCTAssertEqual(api.puts.count, 1, "the user's own edit is a real snapshot")
        XCTAssertEqual(api.puts.first?.body.activities.map(\.id), ["cycling"])
    }

    func testBuild10PurgeStillOwesTheEmptySnapshotWhenTheTokenNeverArrived() async {
        persistPreviousBuild(enabled: true)
        _ = launch()  // no token this launch

        let next = makeRegistration(enabled: false)
        next.updateAPNsToken("aabbcc00")
        await next.awaitPendingOperations()

        XCTAssertEqual(api.puts.count, 1, "the cleared dedupe carries the owed PUT to the next launch")
        XCTAssertEqual(api.puts.first?.body.activities.count, 0)
    }
}
