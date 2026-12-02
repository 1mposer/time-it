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
///
/// The shared files' morning run carries a Dust Alert flag, which the
/// wizard no longer offers (the forecast data has no dust reading). The
/// files stay as they are (the server suite still sends that flag, as
/// older builds do), so here the morning run is authored without it, and
/// the expected bytes are the shared file's with exactly that flag's two
/// pieces taken out. Every other byte is still pinned.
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

    /// The morning run as the wizard can author it now: without Dust Alert.
    private static var morningRunWithoutDust: AuthoredActivity {
        var activity = Build11Activities.morningRun
        activity.displayMetrics.removeAll { $0 == "dustAlert" }
        activity.thresholds["dustAlert"] = nil
        return activity
    }

    /// The two pieces of the shared files that are the morning run's dust
    /// flag: its entry in the shown readings and its limit.
    private static let dustReadingPiece = #","dustAlert""#
    private static let dustLimitPiece = #""dustAlert":{"forbidTrue":true,"required":true,"type":"flag"},"#

    /// The shared file's bytes with the dust flag's two pieces taken out.
    /// Each piece must be found exactly once, so a changed file fails here
    /// rather than slipping past.
    private func sharedBytesWithoutDust(_ fileName: String,
                                        file: StaticString = #filePath, line: UInt = #line) throws -> String {
        var expected = String(decoding: try SharedWireFixtures.data(fileName), as: UTF8.self)
        for piece in [Self.dustReadingPiece, Self.dustLimitPiece] {
            XCTAssertEqual(expected.components(separatedBy: piece).count - 1, 1,
                           "\(fileName) holds the dust piece \(piece) once", file: file, line: line)
            expected = expected.replacingOccurrences(of: piece, with: "")
        }
        return expected
    }

    private func assertBytes(_ encoded: Data, equalTheSharedFile fileName: String,
                             withoutDust: Bool = false,
                             file: StaticString = #filePath, line: UInt = #line) throws {
        let expected = withoutDust
            ? try sharedBytesWithoutDust(fileName, file: file, line: line)
            : String(decoding: try SharedWireFixtures.data(fileName), as: UTF8.self)
        XCTAssertEqual(String(decoding: encoded, as: UTF8.self), expected,
                       "the client's bytes differ from \(fileName)", file: file, line: line)
    }

    func testTheRatingBodyForEveryActivityShapeIsTheSharedBytes() throws {
        let activities = try [Self.morningRunWithoutDust, Build11Activities.stargazing]
            .map { try savedThroughTheEditor($0) }
        let request = RatingRequest(lat: Build11Activities.homeLatitude,
                                    lon: Build11Activities.homeLongitude,
                                    activities: activities.map(\.activityInput))

        try assertBytes(sortedKeysEncoder.encode(request), equalTheSharedFile: "rating.encoded.json",
                        withoutDust: true)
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
        let stored = try [Self.morningRunWithoutDust, Build11Activities.stargazing]
            .map { try savedThroughTheEditor($0) } + [Build11Activities.dormantPadel]

        let body = try await capturedSnapshot(storing: stored)

        try assertBytes(sortedKeysEncoder.encode(body), equalTheSharedFile: "device-snapshot.encoded.json",
                        withoutDust: true)
    }

    func testTheDormantSnapshotIsTheSharedBytes() async throws {
        let body = try await capturedSnapshot(storing: [Build11Activities.dormantPadel])

        try assertBytes(sortedKeysEncoder.encode(body), equalTheSharedFile: "device-snapshot-dormant.encoded.json")
    }
}
