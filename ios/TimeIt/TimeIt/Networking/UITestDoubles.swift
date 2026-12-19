#if DEBUG
import Combine
import CoreLocation
import Foundation
import SwiftUI

// The XCUI stand-ins for every seam the UI-test launch path swaps (wired in
// TimeItApp under UITEST_* launch arguments). DEBUG-only; never ships. The
// rating stand-in and its fixture live in MockRatingService.swift.

/// Fixed-fix location stand-in for UI tests: seeded with a coordinate, left
/// nil (the no-location path), or forced to .denied.
///
/// With UITEST_LOCATION_LATE (beside UITEST_LOCATION) the fix arrives the
/// way the real provider delivers it: access is granted but there is no
/// fix at launch, the fix lands a moment later, and a refined fix a few
/// metres away follows — a launch must still rate exactly once.
@MainActor
final class StaticLocationProvider: LocationProviding {
    private(set) var location: CLLocation?
    let authorizationStatus: CLAuthorizationStatus
    private let locationSubject: CurrentValueSubject<CLLocation?, Never>

    init(location: CLLocation? = nil, authorization: CLAuthorizationStatus? = nil) {
        authorizationStatus = authorization ?? (location == nil ? .notDetermined : .authorizedWhenInUse)
        let deliversLate = location != nil && ProcessInfo.processInfo.arguments.contains("UITEST_LOCATION_LATE")
        self.location = deliversLate ? nil : location
        locationSubject = CurrentValueSubject(self.location)
        if deliversLate, let location {
            deliverLate(location)
        }
    }

    private func deliverLate(_ fix: CLLocation) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            self.publish(fix)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            // About 30 m away: a refinement, not a move.
            self.publish(CLLocation(latitude: fix.coordinate.latitude + 0.0003,
                                    longitude: fix.coordinate.longitude))
        }
    }

    private func publish(_ fix: CLLocation) {
        location = fix
        locationSubject.send(fix)
    }

    var locationPublisher: AnyPublisher<CLLocation?, Never> {
        locationSubject.eraseToAnyPublisher()
    }

    var authorizationPublisher: AnyPublisher<CLAuthorizationStatus, Never> {
        Just(authorizationStatus).eraseToAnyPublisher()
    }

    var locationFailurePublisher: AnyPublisher<Void, Never> {
        Empty().eraseToAnyPublisher()
    }

    func requestLocation() {}
    func requestAuthorization() {}
}

/// Town-name stand-in for the header and the Location screen, so the Mac
/// can photograph a real town name and a lookup that never ends.
/// `UITEST_TOWN=<name>` answers that name; `UITEST_TOWN_LOOKUP_HANGS` keeps
/// the lookup running for 10 minutes ("Finding…" stays). Neither argument:
/// no resolver at all, as before.
struct UITestPlaceNameLookup: PlaceNameLooking {
    enum Answer {
        case town(String)
        case neverAnswers
    }

    let answer: Answer

    func townName(latitude: Double, longitude: Double) async throws -> String? {
        switch answer {
        case .town(let name):
            return name
        case .neverAnswers:
            try? await Task.sleep(nanoseconds: 600_000_000_000)
            return nil
        }
    }

    /// The resolver a mock run uses, or nil when neither argument is given.
    /// Its names are kept in a suite of their own, emptied at every launch,
    /// so no town carries over from one UI test to the next.
    @MainActor
    static func resolver(from arguments: [String]) -> CurrentTownNameResolver? {
        let answer: Answer
        if arguments.contains("UITEST_TOWN_LOOKUP_HANGS") {
            answer = .neverAnswers
        } else if let townName = ProcessInfo.uiTestTownName(from: arguments) {
            answer = .town(townName)
        } else {
            return nil
        }
        let suiteName = "uitest.townNames"
        guard let townNameDefaults = UserDefaults(suiteName: suiteName) else { return nil }
        townNameDefaults.removePersistentDomain(forName: suiteName)
        return CurrentTownNameResolver(lookup: UITestPlaceNameLookup(answer: answer),
                                       defaults: townNameDefaults)
    }
}

/// In-memory Keychain stand-in — UI-test opt-ins never touch the real one.
final class UITestKeychain: KeychainStoring {
    private var storage: [String: String] = [:]

    func read(key: String) -> String? {
        storage[key]
    }

    func write(key: String, value: String) {
        storage[key] = value
    }
}

/// Always-succeeding devices route — the XCUI opt-in flow needs no server.
struct UITestDevicesAPI: DeviceSnapshotSending {
    func putSnapshot(deviceId: String, body: DeviceSnapshotBody) async throws {}
    func deleteDevice(deviceId: String) async throws {}
}

/// Deterministic erase route for XCUI — "Delete my data" needs no server.
/// A 204 by default; UITEST_ERASE_FAIL = the server answers a 500 (the
/// erase provably did not happen); UITEST_ERASE_TIMEOUT = the call times
/// out (the erase may or may not have happened); UITEST_ERASE_HANG = the
/// call stays in flight for 30 s, then times out — the window a test needs
/// to look at the screen mid-call. Each throws what the real client throws
/// in that case. Every call is counted (`uitest.eraseCalls`).
struct UITestEraseAPI: DeviceDataErasing {
    enum Outcome {
        case erased
        case refusedByServer
        case timedOut
        case hangsThenTimesOut
    }

    let outcome: Outcome

    init(arguments: [String]) {
        if arguments.contains("UITEST_ERASE_FAIL") {
            outcome = .refusedByServer
        } else if arguments.contains("UITEST_ERASE_TIMEOUT") {
            outcome = .timedOut
        } else if arguments.contains("UITEST_ERASE_HANG") {
            outcome = .hangsThenTimesOut
        } else {
            outcome = .erased
        }
    }

    func eraseDeviceData(deviceId: String) async throws {
        await MainActor.run { UITestCallRecorder.shared.eraseCallCount += 1 }
        switch outcome {
        case .hangsThenTimesOut:
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            throw DataEraseError.classifyingTransportFailure(URLError(.timedOut))
        case .erased:
            return
        case .refusedByServer:
            throw DataEraseError.provenNotErased
        case .timedOut:
            throw DataEraseError.classifyingTransportFailure(URLError(.timedOut))
        }
    }
}

/// Deterministic feedback route for XCUI: succeeds, or throws a 500 under
/// UITEST_FEEDBACK_FAIL. The last body sent is recorded
/// (`uitest.lastFeedback`) so a test can see what the sheet sent.
struct UITestFeedbackAPI: SuggestionSending {
    let fails: Bool

    func send(_ body: FeedbackBody) async throws {
        await MainActor.run {
            UITestCallRecorder.shared.lastFeedback = "\(body.kind.rawValue): \(body.message)"
        }
        if fails {
            throw APIError.serverError(statusCode: 500)
        }
    }
}

/// Counts the mock's `fetchRatings` calls so XCUI can prove a refetch
/// happened (the pull-to-refresh test) — read through `UITestFetchCountProbe`.
@MainActor
final class UITestFetchCounter: ObservableObject {
    static let shared = UITestFetchCounter()
    @Published var count = 0
}

/// What the other doubles were asked to do, so XCUI can check the call and
/// not only the screen — read through `UITestFetchCountProbe`.
@MainActor
final class UITestCallRecorder: ObservableObject {
    static let shared = UITestCallRecorder()
    /// The last rating request's coordinates at 2 dp, "lat,lon"; "none"
    /// before the first.
    @Published var lastRatingCoordinates = "none"
    @Published var eraseCallCount = 0
    /// "<kind>: <message>" of the last feedback sent; "none" before the first.
    @Published var lastFeedback = "none"
    @Published var pushPermissionRequestCount = 0

    nonisolated static func coordinateText(lat: Double, lon: Double) -> String {
        String(format: "%.2f,%.2f", locale: Locale(identifier: "en_US_POSIX"), lat, lon)
    }
}

/// 1pt, invisible accessibility elements whose values are what the doubles
/// recorded: `uitest.fetchCount` (the mock fetch count, a bare integer),
/// `uitest.lastCoordinates`, `uitest.eraseCalls`, `uitest.lastFeedback`,
/// `uitest.pushPrompts`. Mounted on the dashboard in UI-test mock runs only,
/// so a test reads them with the dashboard on screen.
struct UITestFetchCountProbe: View {
    @ObservedObject private var counter = UITestFetchCounter.shared
    @ObservedObject private var recorder = UITestCallRecorder.shared

    var body: some View {
        HStack(spacing: 0) {
            probe("uitest.fetchCount", label: "Fetch count", value: "\(counter.count)")
            probe("uitest.lastCoordinates", label: "Last coordinates", value: recorder.lastRatingCoordinates)
            probe("uitest.eraseCalls", label: "Erase calls", value: "\(recorder.eraseCallCount)")
            probe("uitest.lastFeedback", label: "Last feedback", value: recorder.lastFeedback)
            probe("uitest.pushPrompts", label: "Push prompts", value: "\(recorder.pushPermissionRequestCount)")
        }
        .allowsHitTesting(false)
    }

    private func probe(_ identifier: String, label: String, value: String) -> some View {
        Color.clear
            .frame(width: 1, height: 1)
            .accessibilityElement()
            .accessibilityIdentifier(identifier)
            .accessibilityLabel(label)
            .accessibilityValue(value)
    }
}

extension ProcessInfo {
    /// The UI-test clock pin: the instant in a `UITEST_NOW=<ISO8601>` launch
    /// argument (e.g. `UITEST_NOW=2026-06-19T00:30:00Z`); nil when absent or
    /// malformed. Read only in a UI-test mock run.
    static func uiTestNow(from arguments: [String]) -> Date? {
        let prefix = "UITEST_NOW="
        guard let argument = arguments.first(where: { $0.hasPrefix(prefix) }) else { return nil }
        return ISO8601DateFormatter().date(from: String(argument.dropFirst(prefix.count)))
    }

    /// The UI-test town name: the text after `UITEST_TOWN=` (spaces allowed,
    /// e.g. `UITEST_TOWN=Dubai`); nil when absent or empty.
    static func uiTestTownName(from arguments: [String]) -> String? {
        let prefix = "UITEST_TOWN="
        guard let argument = arguments.first(where: { $0.hasPrefix(prefix) }) else { return nil }
        let townName = String(argument.dropFirst(prefix.count))
        return townName.isEmpty ? nil : townName
    }

    /// The UI-test appearance pin: `UITEST_APPEARANCE=dark` / `=light` → that
    /// scheme; nil (follow the system) when absent or any other value. Read
    /// only in a UI-test mock run.
    static func uiTestAppearance(from arguments: [String]) -> ColorScheme? {
        let prefix = "UITEST_APPEARANCE="
        guard let argument = arguments.first(where: { $0.hasPrefix(prefix) }) else { return nil }
        switch argument.dropFirst(prefix.count) {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
    }
}

/// Deterministic permission prompt: grants unless UITEST_PUSH_DENY. Each
/// prompt is counted (`uitest.pushPrompts`).
struct UITestPushAuthorizer: NotificationAuthorizing {
    let grants: Bool

    func requestAuthorization() async -> Bool {
        await MainActor.run { UITestCallRecorder.shared.pushPermissionRequestCount += 1 }
        return grants
    }
}
#endif
