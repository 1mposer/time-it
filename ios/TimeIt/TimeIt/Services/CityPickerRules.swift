import CoreLocation
import Foundation

/// The rules behind Set Location (the city search), kept out of the view so
/// they can be tested without a screen.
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
        /// Whether the phone's own position can be used at all (the one
        /// rule: `HomeLocationStatus.canUseCurrentLocation`). Unusable rows
        /// draw grey.
        let isUsable: Bool
        let tap: UseCurrentLocationTap
    }

    static func useCurrentLocationRow(homeName: String?,
                                      authorization: CLAuthorizationStatus) -> UseCurrentLocationRow {
        switch authorization {
        case .denied:
            // Never offers to drop a picked city: with location off the app
            // would be left with no location at all (note 8).
            return UseCurrentLocationRow(subtitle: LocationScreenCopy.offSubtitle,
                                         linkText: LocationScreenCopy.openSettingsLink,
                                         showsCheckmark: false,
                                         isUsable: true,
                                         tap: .openSystemSettings)
        case .restricted:
            // Settings cannot lift a restriction, so there is nothing to open.
            return UseCurrentLocationRow(subtitle: LocationScreenCopy.restrictedSubtitle,
                                         linkText: nil,
                                         showsCheckmark: false,
                                         isUsable: true,
                                         tap: .nothing)
        default:
            let pickedCity = homeName?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let pickedCity, !pickedCity.isEmpty {
                return UseCurrentLocationRow(
                    subtitle: LocationScreenCopy.replacesSubtitle(homeName: pickedCity),
                    linkText: nil, showsCheckmark: false, isUsable: true,
                    tap: .clearPickedCity)
            }
            // The tick means the phone's position is the one in use, which
            // needs permission; before the question is asked it is not.
            return UseCurrentLocationRow(subtitle: nil, linkText: nil,
                                         showsCheckmark: authorization != .notDetermined,
                                         isUsable: true,
                                         tap: .clearPickedCity)
        }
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

    /// Country names as the device words them. STUB — empty until the next commit.
    static let deviceCountryNames: Set<String> = []

    static func resultRow(for place: SavedLocation,
                          pickedHome: SavedLocation?,
                          countryNames: Set<String> = CityPickerRules.deviceCountryNames) -> CityResultRow {
        // `SavedLocation.region` is the geocoder's disambiguation line, most
        // specific part first and the country last ("Texas, United States").
        // The frames draw the country before the city and the rest on the
        // right. A region with no comma is a country alone.
        let regionParts = (place.region ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let countryPrefix = regionParts.last
        let trailingRegion = regionParts.count > 1 ? regionParts.dropLast().joined(separator: ", ") : nil
        return CityResultRow(countryPrefix: countryPrefix,
                             city: place.name,
                             trailingRegion: trailingRegion,
                             isPickedHome: place == pickedHome)
    }

    /// The last finished search, as the view needs to word it.
    enum SearchOutcome: Equatable {
        case idle, found, empty, errored
    }

    /// The line under the search field after a search; nil when there is nothing to say.
    static func message(for outcome: SearchOutcome) -> String? {
        switch outcome {
        case .idle, .found: return nil
        case .empty: return LocationScreenCopy.noPlacesFoundMessage
        case .errored: return LocationScreenCopy.searchFailedMessage
        }
    }
}
