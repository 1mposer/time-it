import CoreLocation
import Foundation

/// The rules behind Set Location (the city search), kept out of the view so
/// they can be tested without a screen. STUB — the rules are written in the
/// next commit.
enum CityPickerRules {

    /// What tapping the "Use current location" row does.
    enum UseCurrentLocationTap: Equatable {
        /// Forget the picked city, so the phone's own position is used again.
        case clearPickedCity
        /// Open the system Settings page of this app.
        case openSystemSettings
        case nothing
    }

    /// The "Use current location" row at the top of Set Location.
    struct UseCurrentLocationRow: Equatable {
        /// The small line under the label: "Replaces Paris", "Off", "Restricted".
        let subtitle: String?
        /// The accent-coloured link after the subtitle ("Open Settings"), when the row has one.
        let linkText: String?
        /// The tick shown while the phone's own position is the one in use.
        let showsCheckmark: Bool
        let tap: UseCurrentLocationTap
    }

    static func useCurrentLocationRow(homeName: String?,
                                      authorization: CLAuthorizationStatus) -> UseCurrentLocationRow {
        UseCurrentLocationRow(subtitle: "stub", linkText: "stub", showsCheckmark: true, tap: .nothing)
    }

    /// One search result, split the way the approved frames draw it:
    /// "France, **Paris**" with the state or province on the right.
    struct CityResultRow: Equatable {
        /// Grey text before the city ("France", "United States"); nil when the result has none.
        let countryPrefix: String?
        let city: String
        /// Right-aligned grey text ("Texas", "Ontario"); nil when the result has none.
        let trailingRegion: String?
        /// True when this result is the city already picked as home (it gets the tick).
        let isPickedHome: Bool
    }

    static func resultRow(for place: SavedLocation, pickedHome: SavedLocation?) -> CityResultRow {
        CityResultRow(countryPrefix: "stub", city: "", trailingRegion: "stub", isPickedHome: true)
    }

    /// The last finished search, as the view needs to word it.
    enum SearchOutcome: Equatable {
        case idle, found, empty, errored
    }

    /// The line under the search field after a search; nil when there is nothing to say.
    static func message(for outcome: SearchOutcome) -> String? {
        "stub"
    }
}
