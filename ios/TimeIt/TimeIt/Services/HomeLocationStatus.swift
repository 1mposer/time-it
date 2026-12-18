import CoreLocation

/// What the Location screen and Settings' Home row say, and whether "Use
/// current location" can be offered (fresh-eyes notes 3 + 8). Pure, so the
/// truth table is pinned by `HomeLocationStatusTests` and
/// `LocationSummaryTests`.
enum HomeLocationStatus {

    /// False while location is denied or restricted: clearing the picked
    /// city then would leave the app with no location at all (note 8).
    static func canUseCurrentLocation(authorization: CLAuthorizationStatus) -> Bool {
        authorization != .denied && authorization != .restricted
    }
}

// MARK: The Location screen's status card

extension HomeLocationStatus {

    /// Which of the six drawn states the Location screen is in.
    enum State: Equatable {
        case usingCurrentLocation, finding, homeSet, notAsked, denied, restricted
    }

    /// The one action the screen offers under the status card.
    enum Action: Equatable {
        /// The "Change location" row, which opens Set Location.
        case changeLocation
        /// The filled "Choose location" button, which also opens Set Location.
        case chooseLocation
    }

    /// Everything the status card and its action draw.
    struct Summary: Equatable {
        let state: State
        /// The small grey title above the card.
        let title: String
        /// The value inside the card, after the icon.
        let value: String
        /// An SF Symbol name.
        let symbolName: String
        let action: Action

        /// What VoiceOver reads for the card.
        var spokenDescription: String {
            LocationScreenCopy.spokenStatus(title: title, value: value)
        }
    }

    /// Which state the Location screen is in, and what its card shows.
    ///
    /// - A picked city wins over everything else, including a denied or
    ///   restricted permission (the app uses that city) and a town lookup
    ///   still running.
    /// - Without a picked city the permission decides. A town name is only
    ///   trusted while access is allowed, so a name left over from before a
    ///   denial is never shown as "in use".
    /// - Allowed with no town name: "Finding…" while the app is still waiting
    ///   for a position or a name (`isFindingCurrentLocation`), otherwise
    ///   "Current location" (the position is used, the name did not come).
    static func summary(homeName: String?,
                        authorization: CLAuthorizationStatus,
                        currentTownName: String?,
                        isFindingCurrentLocation: Bool) -> Summary {
        if let pickedCity = trimmedNonEmpty(homeName) {
            return Summary(state: .homeSet,
                           title: LocationScreenCopy.homeGroupTitle,
                           value: pickedCity,
                           symbolName: LocationScreenCopy.homeSymbol,
                           action: .changeLocation)
        }
        switch authorization {
        case .denied:
            return noLocationSummary(state: .denied, value: LocationScreenCopy.offValue)
        case .restricted:
            return noLocationSummary(state: .restricted, value: LocationScreenCopy.restrictedValue)
        case .notDetermined:
            return noLocationSummary(state: .notAsked, value: LocationScreenCopy.notSetValue)
        default:
            if let town = trimmedNonEmpty(currentTownName) {
                return currentLocationSummary(value: town)
            }
            if isFindingCurrentLocation {
                return Summary(state: .finding,
                               title: LocationScreenCopy.locationGroupTitle,
                               value: LocationScreenCopy.findingValue,
                               symbolName: LocationScreenCopy.findingSymbol,
                               action: .changeLocation)
            }
            return currentLocationSummary(value: LocationScreenCopy.currentLocationFallbackValue)
        }
    }

    /// Whether the app is still waiting for the phone's position or for its
    /// town name, so the card says "Finding…" rather than "Current location".
    /// - A known town ends the wait. A running lookup is a wait.
    /// - With a position and no town, the wait lasts until a lookup has run
    ///   and ended without a name (`townLookupHasEnded`: it failed, the place
    ///   has no town, or this build looks nothing up). Before it starts —
    ///   for instance in the moment a picked city is cleared — the card must
    ///   not claim "Current location" and then change its mind.
    /// - With no position, the wait lasts until the fix fails.
    static func isFindingCurrentLocation(hasFix: Bool,
                                         locationFailed: Bool,
                                         townIsKnown: Bool,
                                         townLookupIsRunning: Bool,
                                         townLookupHasEnded: Bool) -> Bool {
        if townIsKnown { return false }
        if townLookupIsRunning { return true }
        if hasFix { return !townLookupHasEnded }
        return !locationFailed
    }

    private static func currentLocationSummary(value: String) -> Summary {
        Summary(state: .usingCurrentLocation,
                title: LocationScreenCopy.locationGroupTitle,
                value: value,
                symbolName: LocationScreenCopy.usingCurrentLocationSymbol,
                action: .changeLocation)
    }

    /// Not set, off and restricted: the grey slash icon and the filled button.
    private static func noLocationSummary(state: State, value: String) -> Summary {
        Summary(state: state,
                title: LocationScreenCopy.locationGroupTitle,
                value: value,
                symbolName: LocationScreenCopy.noLocationSymbol,
                action: .chooseLocation)
    }

    private static func trimmedNonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
