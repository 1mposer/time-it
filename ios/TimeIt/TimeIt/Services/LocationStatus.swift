import CoreLocation
import Foundation

/// What the app knows right now about its own location, in one observable
/// place: the permission, the town found for the phone's position, and
/// whether it is still being found. The main screen's model keeps it up to
/// date; the Location screen, Settings' Home row and the city search read it,
/// so all of them answer "where does this app think I am?" the same way and
/// change while they are open.
///
/// The picked home city is not held here: it lives in `PreferencesStore`,
/// and the readers pass its name to `summary(homeName:)`.
@MainActor
final class LocationStatus: ObservableObject {
    @Published private(set) var authorization: CLAuthorizationStatus
    /// The town found for the phone's own position; nil when no real name is
    /// known (never the word "Current location").
    @Published private(set) var currentTownName: String?
    @Published private(set) var isFindingCurrentLocation: Bool

    init(authorization: CLAuthorizationStatus = .notDetermined,
         currentTownName: String? = nil,
         isFindingCurrentLocation: Bool = false) {
        self.authorization = authorization
        self.currentTownName = currentTownName
        self.isFindingCurrentLocation = isFindingCurrentLocation
    }

    /// Replaces what is known. A value that did not change publishes
    /// nothing, so an open screen is not redrawn for no reason.
    func update(authorization newAuthorization: CLAuthorizationStatus,
                currentTownName newCurrentTownName: String?,
                isFindingCurrentLocation newIsFindingCurrentLocation: Bool) {
        if authorization != newAuthorization { authorization = newAuthorization }
        if currentTownName != newCurrentTownName { currentTownName = newCurrentTownName }
        if isFindingCurrentLocation != newIsFindingCurrentLocation {
            isFindingCurrentLocation = newIsFindingCurrentLocation
        }
    }

    /// Whether "Use current location" may be offered (the never-drop rule).
    var canUseCurrentLocation: Bool {
        HomeLocationStatus.canUseCurrentLocation(authorization: authorization)
    }

    /// The card's state, title, value, icon and action.
    func summary(homeName: String?) -> HomeLocationStatus.Summary {
        HomeLocationStatus.summary(homeName: homeName,
                                   authorization: authorization,
                                   currentTownName: currentTownName,
                                   isFindingCurrentLocation: isFindingCurrentLocation)
    }
}
