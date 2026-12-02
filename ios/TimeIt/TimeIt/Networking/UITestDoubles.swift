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
@MainActor
final class StaticLocationProvider: LocationProviding {
    let location: CLLocation?
    let authorizationStatus: CLAuthorizationStatus

    init(location: CLLocation? = nil, authorization: CLAuthorizationStatus? = nil) {
        self.location = location
        authorizationStatus = authorization ?? (location == nil ? .notDetermined : .authorizedWhenInUse)
    }

    var locationPublisher: AnyPublisher<CLLocation?, Never> {
        Just(location).eraseToAnyPublisher()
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
/// out (the erase may or may not have happened). Each throws what the real
/// client throws in that case.
struct UITestEraseAPI: DeviceDataErasing {
    enum Outcome {
        case erased
        case refusedByServer
        case timedOut
    }

    let outcome: Outcome

    init(arguments: [String]) {
        if arguments.contains("UITEST_ERASE_FAIL") {
            outcome = .refusedByServer
        } else if arguments.contains("UITEST_ERASE_TIMEOUT") {
            outcome = .timedOut
        } else {
            outcome = .erased
        }
    }

    func eraseDeviceData(deviceId: String) async throws {
        switch outcome {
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
/// UITEST_FEEDBACK_FAIL.
struct UITestFeedbackAPI: SuggestionSending {
    let fails: Bool

    func send(_ body: FeedbackBody) async throws {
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

/// A 1pt, invisible accessibility element (`uitest.fetchCount`) whose value
/// is the mock fetch count. Mounted on the dashboard in UI-test mock runs only.
struct UITestFetchCountProbe: View {
    @ObservedObject private var counter = UITestFetchCounter.shared

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .accessibilityElement()
            .accessibilityIdentifier("uitest.fetchCount")
            .accessibilityLabel("Fetch count")
            .accessibilityValue("\(counter.count)")
            .allowsHitTesting(false)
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

/// Deterministic permission prompt: grants unless UITEST_PUSH_DENY.
struct UITestPushAuthorizer: NotificationAuthorizing {
    let grants: Bool

    func requestAuthorization() async -> Bool {
        grants
    }
}
#endif
