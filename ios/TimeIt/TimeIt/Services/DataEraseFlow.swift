import Foundation

/// "Delete my data" (owner ruling 29): the Settings row's whole flow, kept
/// out of the view so the order of operations is tested.
///
/// 1. The row asks first (a system alert; Cancel does nothing).
/// 2. Delete stops push sync locally — nothing is sent at this step.
/// 3. The erase route is called with the current install ID.
/// 4. Only on the server's 204: a new install ID is minted and stored
///    FIRST, then every store holding the user's data is cleared, and the
///    view returns to the first-launch dashboard (no success alert).
///
/// Any failure (offline, 429, 5xx, anything but a 204) deletes nothing on
/// the phone, restores push exactly, and shows the failure alert. There is
/// no automatic retry, and the row is disabled while the call is in flight.
@MainActor
final class DataEraseFlow: ObservableObject {

    /// The "Are you sure…?" alert is up.
    @Published var isConfirmationPresented = false
    /// The "Couldn't delete your data" alert is up.
    @Published var isFailurePresented = false
    /// True while the erase call is in flight — the row is disabled.
    @Published private(set) var isErasing = false
    /// True once the server confirmed and the phone is wiped — the view
    /// closes Settings onto the empty dashboard.
    @Published private(set) var hasErased = false

    private let registration: DeviceRegistration
    private let api: DeviceDataErasing
    private let store: ActivityStore
    private let preferences: PreferencesStore
    private let passedDays: PassedDayStore
    private let forecastCache: ForecastCache

    /// Shared singletons are resolved here, not as default arguments (the
    /// same main-actor rule as DeviceRegistration's dependencies).
    init(registration: DeviceRegistration,
         api: DeviceDataErasing? = nil,
         store: ActivityStore? = nil,
         preferences: PreferencesStore? = nil,
         passedDays: PassedDayStore? = nil,
         forecastCache: ForecastCache? = nil) {
        self.registration = registration
        self.api = api ?? Self.defaultEraseAPI()
        self.store = store ?? ActivityStore.shared
        self.preferences = preferences ?? PreferencesStore.shared
        self.passedDays = passedDays ?? PassedDayStore.shared
        // A second handle on the dashboard's cache file — clearing it also
        // empties the dashboard's in-memory copy (see ForecastCache).
        self.forecastCache = forecastCache ?? ForecastCache.standard()
    }

    /// The real route, or the UI-test stand-in in a UI-test mock run.
    private static func defaultEraseAPI() -> DeviceDataErasing {
        #if DEBUG
        if ProcessInfo.processInfo.isUITestMockRun {
            return UITestEraseAPI(fails: ProcessInfo.processInfo.arguments.contains("UITEST_ERASE_FAIL"))
        }
        #endif
        return DevicesClient.shared
    }

    // MARK: the row and its alerts

    /// The row's tap: ask first. Ignored while a call is in flight.
    func askToErase() {
        guard !isErasing else { return }
        isConfirmationPresented = true
    }

    /// Cancel: nothing changes, nothing is sent.
    func cancelErase() {
        isConfirmationPresented = false
    }

    /// Delete, from the confirmation alert. A second confirm while the call
    /// is in flight is ignored — one request per tap, never a retry.
    func confirmErase() async {
        isConfirmationPresented = false
        guard !isErasing else { return }
        isErasing = true
        defer { isErasing = false }

        // Read before anything changes: the record the server erases.
        let erasedInstallId = registration.installId
        await registration.suspendSyncForErase()
        do {
            try await api.eraseDeviceData(deviceId: erasedInstallId)
        } catch {
            // Nothing on the phone has been touched yet.
            registration.endSyncSuspensionForErase()
            isFailurePresented = true
            return
        }

        // The server confirmed. New install ID first, then the stores.
        registration.adoptFreshInstallAfterErase()
        clearEveryUserStore()
        registration.endSyncSuspensionForErase()
        hasErased = true
    }

    /// Everything the app stores about the user (owner ruling 29). Kept:
    /// Units, Appearance and the one-time UI markers — display settings,
    /// not data about the user. The push keys and the install ID were
    /// handled by `adoptFreshInstallAfterErase()` just before.
    private func clearEveryUserStore() {
        store.eraseAll()
        preferences.eraseUserData()
        passedDays.reset()
        forecastCache.clear()
    }
}
