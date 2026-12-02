import CoreLocation
import XCTest
@testable import TimeIt

/// What the wizard authors reaches the server byte for byte as the server's
/// own fixtures say. Each Activity is built the way the editor builds one (an
/// `ActivityDraft` turned into an Activity by its `result`), then encoded by
/// the production body types, and compared with the compact
/// `*.encoded.json` files under `tests/fixtures/build11-wire/`. The server
/// suite sends those same files through its real routes and checks they
/// match the build-11 bodies, so one file has two readers.
///
/// The only departure from the app's encoder is `.sortedKeys`: the app's
/// thresholds are a dictionary, whose key order varies run to run, and JSON
/// does not care about key order.
@MainActor
final class WizardWireBytesTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "WizardWireBytesTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private var sortedKeysEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return encoder
    }

    /// The Activity the editor saves from a draft of `activity`.
    private func savedThroughTheEditor(_ activity: AuthoredActivity,
                                       file: StaticString = #filePath, line: UInt = #line) throws -> AuthoredActivity {
        let draft = ActivityDraft(from: activity)
        let result = draft.result(against: StaticMetricCatalog())
        XCTAssertEqual(result.issues, [], "the draft is saveable", file: file, line: line)
        return try XCTUnwrap(result.activity, file: file, line: line)
    }

    private func assertBytes(_ encoded: Data, equalTheSharedFile fileName: String,
                             file: StaticString = #filePath, line: UInt = #line) throws {
        let expected = try SharedWireFixtures.data(fileName)
        XCTAssertEqual(String(decoding: encoded, as: UTF8.self), String(decoding: expected, as: UTF8.self),
                       "the client's bytes differ from \(fileName)", file: file, line: line)
    }

    func testTheRatingBodyForEveryActivityShapeIsTheSharedBytes() throws {
        let activities = try [Build11Activities.morningRun, Build11Activities.stargazing]
            .map { try savedThroughTheEditor($0) }
        let request = RatingRequest(lat: Build11Activities.homeLatitude,
                                    lon: Build11Activities.homeLongitude,
                                    activities: activities.map(\.activityInput))

        try assertBytes(sortedKeysEncoder.encode(request), equalTheSharedFile: "rating.encoded.json")
    }

    /// The push snapshot as DeviceRegistration builds it from the stored
    /// list: the dormant Activity is left out, the home goes at 2 dp.
    private func capturedSnapshot(storing activities: [AuthoredActivity]) async throws -> DeviceSnapshotBody {
        let api = FakeDevicesAPI()
        let preferences = PreferencesStore(defaults: defaults)
        preferences.homeLocation = SavedLocation(name: "Dubai",
                                                 lat: Build11Activities.homeLatitude,
                                                 lon: Build11Activities.homeLongitude)
        defaults.set(true, forKey: DeviceRegistration.enabledKey)
        let registration = DeviceRegistration(api: api,
                                              keychain: FakeKeychain(),
                                              store: ActivityStore(defaults: defaults, seeds: activities),
                                              preferences: preferences,
                                              locationProvider: FakeLocationProvider(),
                                              authorizer: FakePushAuthorizer(),
                                              registerForRemoteNotifications: {},
                                              unregisterForRemoteNotifications: {},
                                              defaults: defaults,
                                              now: { Date(timeIntervalSince1970: 1_755_400_000) })
        registration.updateAPNsToken(Build11Activities.apnsToken)
        await registration.awaitPendingOperations()
        XCTAssertEqual(api.puts.count, 1, "the token receipt sends one snapshot")
        return try XCTUnwrap(api.puts.last?.body)
    }

    func testTheDeviceSnapshotIsTheSharedBytes() async throws {
        let stored = try [Build11Activities.morningRun, Build11Activities.stargazing]
            .map { try savedThroughTheEditor($0) } + [Build11Activities.dormantPadel]

        let body = try await capturedSnapshot(storing: stored)

        try assertBytes(sortedKeysEncoder.encode(body), equalTheSharedFile: "device-snapshot.encoded.json")
    }

    func testTheDormantSnapshotIsTheSharedBytes() async throws {
        let body = try await capturedSnapshot(storing: [Build11Activities.dormantPadel])

        try assertBytes(sortedKeysEncoder.encode(body), equalTheSharedFile: "device-snapshot-dormant.encoded.json")
    }
}
