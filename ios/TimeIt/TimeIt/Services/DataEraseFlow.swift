import Foundation

/// "Delete my data" (owner ruling 29): the Settings row's whole flow, kept
/// out of the view so the order of operations is tested.
///
/// 1. The row asks first (a system alert; Cancel does nothing).
/// 2. Delete stops push sync locally — nothing is sent at this step.
/// 3. The erase route is called with the current install ID.
/// 4. Only on the server's 204: a new install ID is minted and stored
///    FIRST, then every store holding the user's data is cleared, and only
///    then the success alert is raised. Settings stays open under it; its
///    OK closes Settings onto the first-launch dashboard.
///
/// Any failure (offline, a timeout, 429, 5xx, anything but a 204) deletes
/// nothing on the phone, restores push exactly, and shows the failure
/// alert — saying "Nothing was deleted" only when the client proved the
/// server's copy intact (see `DataEraseError`). There is no automatic
/// retry, and the row is disabled while the call is in flight.
@MainActor
final class DataEraseFlow: ObservableObject {

    /// The "Are you sure…?" alert is up.
    @Published var isConfirmationPresented = false
    /// The "Couldn't delete your data" alert is up.
    @Published var isFailurePresented = false
    /// The failure alert's message. Set before the alert is presented and
    /// left alone afterwards, so the text never changes while it fades out.
    @Published private(set) var failureMessage = SettingsCopy.deleteFailureUnconfirmedMessage
    /// True while the erase call is in flight — the row is disabled.
    @Published private(set) var isErasing = false
    /// True once the server confirmed and the phone is wiped.
    @Published private(set) var hasErased = false
    /// The "Your data has been deleted" alert is up. Raised only after the
    /// server's 204 AND the finished wipe; its OK closes Settings onto the
    /// empty first-launch dashboard.
    @Published var isSuccessPresented = false

    private let registration: DeviceRegistration
    private let api: DeviceDataErasing
    private let store: ActivityStore
    private let preferences: PreferencesStore
    private let passedDays: PassedDayStore
    private let forecastCache: ForecastCache
    private let townNames: CurrentTownNameResolver

    /// Shared singletons are resolved here, not as default arguments (the
    /// same main-actor rule as DeviceRegistration's dependencies).
    init(registration: DeviceRegistration,
         api: DeviceDataErasing? = nil,
         store: ActivityStore? = nil,
         preferences: PreferencesStore? = nil,
         passedDays: PassedDayStore? = nil,
         forecastCache: ForecastCache? = nil,
         townNames: CurrentTownNameResolver? = nil) {
        self.registration = registration
        self.api = api ?? Self.defaultEraseAPI()
        self.store = store ?? ActivityStore.shared
        self.preferences = preferences ?? PreferencesStore.shared
        self.passedDays = passedDays ?? PassedDayStore.shared
        // A second handle on the dashboard's cache file — clearing it also
        // empties the dashboard's in-memory copy (see ForecastCache).
        self.forecastCache = forecastCache ?? ForecastCache.standard()
        // The main screen's own resolver, so its names in memory go too.
        self.townNames = townNames ?? CurrentTownNameResolver.shared
    }

    /// The real route, or the UI-test stand-in in a UI-test mock run.
    private static func defaultEraseAPI() -> DeviceDataErasing {
        #if DEBUG
        if ProcessInfo.processInfo.isUITestMockRun {
            return UITestEraseAPI(arguments: ProcessInfo.processInfo.arguments)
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
            failureMessage = Self.failureMessage(for: error)
            isFailurePresented = true
            return
        }

        // The server confirmed. New install ID first, then the stores.
        registration.adoptFreshInstallAfterErase()
        clearEveryUserStore()
        registration.endSyncSuspensionForErase()
        hasErased = true
        // Last: everything the alert says is already true when it shows.
        isSuccessPresented = true
    }

    /// "Nothing was deleted" only when the client proved it. Any error the
    /// client did not classify gets the unconfirmed wording: the screen must
    /// never claim the server's copy is intact without proof.
    private static func failureMessage(for error: Error) -> String {
        switch error as? DataEraseError {
        case .provenNotErased:
            return SettingsCopy.deleteFailureNothingDeletedMessage
        case .unconfirmed, nil:
            return SettingsCopy.deleteFailureUnconfirmedMessage
        }
    }

    /// Everything the app stores about the user (owner ruling 29): the
    /// Activities, the locations and card state (`PreferencesStore`), the
    /// passed-day marks, the saved forecast, and the town name of the phone's
    /// own position. Kept: Units, Appearance and the one-time UI markers —
    /// display settings, not data about the user. The push keys and the
    /// install ID were handled by `adoptFreshInstallAfterErase()` just before.
    private func clearEveryUserStore() {
        store.eraseAll()
        preferences.eraseUserData()
        passedDays.reset()
        forecastCache.clear()
        townNames.eraseAll()
    }
}
