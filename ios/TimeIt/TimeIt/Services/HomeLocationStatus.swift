import CoreLocation

/// What Settings' Home row says, and whether "Use current location" can be
/// offered (fresh-eyes notes 3 + 8). Pure, so the truth table is pinned by
/// `HomeLocationStatusTests`.
enum HomeLocationStatus {

    /// The row's value: the picked city when there is one; otherwise the
    /// truth about device location — never "Using current location" when
    /// access is denied or restricted.
    static func label(homeName: String?, authorization: CLAuthorizationStatus) -> String {
        if let homeName { return homeName }
        return canUseCurrentLocation(authorization: authorization) ? "Using current location" : "Location off"
    }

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
        var spokenDescription: String { "" }
    }

    /// STUB — the rule is written in the next commit.
    static func summary(homeName: String?,
                        authorization: CLAuthorizationStatus,
                        currentTownName: String?,
                        isFindingCurrentLocation: Bool) -> Summary {
        Summary(state: .notAsked, title: "", value: "", symbolName: "", action: .chooseLocation)
    }
}
