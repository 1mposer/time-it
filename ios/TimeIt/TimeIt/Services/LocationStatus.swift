import CoreLocation
import Foundation

/// What the app knows right now about its own location, in one observable
/// place: the permission, the town found for the phone's position, and
/// whether it is still being found. The main screen's model keeps it up to
/// date; the Location screen, Settings' Home row and the city search read it,
/// so all of them answer "where does this app think I am?" the same way and
/// change while they are open. STUB — written in the next commit.
@MainActor
final class LocationStatus: ObservableObject {
    @Published private(set) var authorization: CLAuthorizationStatus
    @Published private(set) var currentTownName: String?
    @Published private(set) var isFindingCurrentLocation: Bool

    init(authorization: CLAuthorizationStatus = .notDetermined,
         currentTownName: String? = nil,
         isFindingCurrentLocation: Bool = false) {
        self.authorization = authorization
        self.currentTownName = currentTownName
        self.isFindingCurrentLocation = isFindingCurrentLocation
    }

    func update(authorization: CLAuthorizationStatus,
                currentTownName: String?,
                isFindingCurrentLocation: Bool) {
    }

    /// Whether "Use current location" may be offered (the never-drop rule).
    var canUseCurrentLocation: Bool { true }

    func summary(homeName: String?) -> HomeLocationStatus.Summary {
        HomeLocationStatus.Summary(state: .notAsked, title: "", value: "", symbolName: "", action: .chooseLocation)
    }
}
