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
        // The never-drop rule lives in one place: HomeLocationStatus. When it
        // says the phone's position cannot be used, the row never offers to
        // drop a picked city (with location off the app would be left with
        // no location at all, note 8).
        guard HomeLocationStatus.canUseCurrentLocation(authorization: authorization) else {
            if authorization == .restricted {
                // Settings cannot lift a restriction, so there is nothing to open.
                return UseCurrentLocationRow(subtitle: LocationScreenCopy.restrictedSubtitle,
                                             linkText: nil, showsCheckmark: false,
                                             isUsable: false, tap: .nothing)
            }
            return UseCurrentLocationRow(subtitle: LocationScreenCopy.offSubtitle,
                                         linkText: LocationScreenCopy.openSettingsLink,
                                         showsCheckmark: false,
                                         isUsable: false, tap: .openSystemSettings)
        }
        let pickedCity = homeName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let pickedCity, !pickedCity.isEmpty {
            return UseCurrentLocationRow(
                subtitle: LocationScreenCopy.replacesSubtitle(homeName: pickedCity),
                linkText: nil, showsCheckmark: false, isUsable: true, tap: .clearPickedCity)
        }
        // The tick means the phone's position is the one in use, which
        // needs permission; before the question is asked it is not.
        return UseCurrentLocationRow(subtitle: nil, linkText: nil,
                                     showsCheckmark: authorization != .notDetermined,
                                     isUsable: true, tap: .clearPickedCity)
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

    /// Every country name in the given languages, plus English always (the
    /// geocoder words a country in the device's language, and an English
    /// name must still be known when the language list is short). Built from
    /// the ISO 3166 regions. `regionName(languageIdentifier, regionCode)`
    /// answers one name; tests inject it. Empty or blank names are dropped,
    /// because an empty name would match the empty text after a trailing comma.
    static func countryNames(
        forLanguages languageIdentifiers: [String],
        regionName: (String, String) -> String? = { languageIdentifier, regionCode in
            Locale(identifier: languageIdentifier).localizedString(forRegionCode: regionCode)
        }
    ) -> Set<String> {
        var languages: [String] = []
        for language in languageIdentifiers + ["en"] where !languages.contains(language) {
            languages.append(language)
        }
        var names = Set<String>()
        for language in languages {
            for region in Locale.Region.isoRegions {
                guard let name = regionName(language, region.identifier) else { continue }
                let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedName.isEmpty { names.insert(trimmedName) }
            }
        }
        return names
    }

    /// The device's own country names (its preferred languages, plus English).
    static let deviceCountryNames: Set<String> = countryNames(forLanguages: Locale.preferredLanguages)

    static func resultRow(for place: SavedLocation,
                          pickedHome: SavedLocation?,
                          countryNames: Set<String> = CityPickerRules.deviceCountryNames) -> CityResultRow {
        // `SavedLocation.region` is the geocoder's disambiguation line, most
        // specific part first ("Texas, United States"). The frames draw the
        // country before the city and the other parts on the right. The
        // string alone cannot say whether its last part is a country or a
        // state, so the last part counts as the country only when it is a
        // country name the device knows. Otherwise the whole region goes on
        // the right and nothing is printed before the city.
        let regionParts = (place.region ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let lowercasedCountryNames = Set(countryNames.map { $0.lowercased() })
        let lastPartIsACountry = regionParts.last.map { lowercasedCountryNames.contains($0.lowercased()) } ?? false
        let countryPrefix = lastPartIsACountry ? regionParts.last : nil
        let partsOnTheRight = lastPartIsACountry ? Array(regionParts.dropLast()) : regionParts
        let trailingRegion = partsOnTheRight.isEmpty ? nil : partsOnTheRight.joined(separator: ", ")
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

/// The city search's row measures that depend on the row's content. The
/// approved frames draw the "Use current location" card 66 dark / 65 light
/// when it carries a second line ("Replaces Paris", "Off · Open Settings"):
/// a row of 64 = 13 + 38 + 13.
enum CityPickerLayoutMetrics {
    /// Above and below a row's words: 12 for one line.
    static let oneLineRowVerticalPadding: CGFloat = 12
    /// Above and below a row's words when a second line is drawn: the
    /// frame's 64-point row less the words' real height, split in two.
    /// Padding, not a fixed height, so the row still grows with larger text.
    static let twoLineRowVerticalPadding: CGFloat = 11
    /// The words of a two-line row (label and second line with their gap) as
    /// a phone draws them at the default text size: the body and footnote
    /// line heights plus the 2-point gap. The frame draws 38; measured 42.
    static let twoLineWordsHeight: CGFloat = 42

    static func rowVerticalPadding(hasSecondLine: Bool) -> CGFloat {
        hasSecondLine ? twoLineRowVerticalPadding : oneLineRowVerticalPadding
    }
}
