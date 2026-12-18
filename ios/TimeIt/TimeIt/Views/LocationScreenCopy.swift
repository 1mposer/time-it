import Foundation

/// Every word, SF Symbol name and accessibility identifier of the Location
/// screen and of Set Location (the city search), from the approved frames
/// (owner, 14 December 2026). Pure, so the tests can read it without a view.
enum LocationScreenCopy {

    // MARK: Location screen

    static let screenTitle = "Location"
    /// Small grey title above the card when the phone's position is in use,
    /// finding, not set, off or restricted.
    static let locationGroupTitle = "Location"
    /// Small grey title above the card when a city was picked.
    static let homeGroupTitle = "Home"

    static let findingValue = "Finding…"
    static let notSetValue = "Not set"
    static let offValue = "Off"
    static let restrictedValue = "Restricted"
    /// Shown when the phone's position is in use but no town name came back
    /// (the lookup failed, or the place has no town).
    static let currentLocationFallbackValue = "Current location"

    static let changeLocationRow = "Change location"
    static let chooseLocationButton = "Choose location"
    static let closeButtonLabel = "Close"
    /// VoiceOver hint on the main screen's top line once it opens this screen.
    static let headerLocationHint = "Opens your location"

    // MARK: SF Symbols (all system symbols, no drawn shapes)

    static let usingCurrentLocationSymbol = "location.fill"
    static let findingSymbol = "location"
    static let homeSymbol = "house"
    /// Not set, off and restricted share one grey icon.
    static let noLocationSymbol = "location.slash"
    static let changeLocationSymbol = "magnifyingglass"
    static let rowChevronSymbol = "chevron.right"
    static let closeSymbol = "xmark"
    static let searchFieldSymbol = "magnifyingglass"
    static let pickedCitySymbol = "checkmark"
    static let useCurrentLocationSymbol = "location.fill"
    static let openSettingsArrowSymbol = "arrow.up.right"

    // MARK: Set Location

    static let setLocationTitle = "Set Location"
    static let useCurrentLocationRow = "Use current location"
    static let searchPlaceholder = "Search for a city"
    static let searchFooter = "Choosing a city saves it as your home location."
    static let noPlacesFoundMessage = "No places found — try a different search."
    static let searchFailedMessage = "Search failed — check your connection and try again."
    static let offSubtitle = "Off"
    static let restrictedSubtitle = "Restricted"
    static let openSettingsLink = "Open Settings"
    static let cancelButton = "Cancel"

    /// "Replaces Paris" under the "Use current location" row.
    static func replacesSubtitle(homeName: String) -> String {
        "Replaces \(homeName)"
    }

    /// The status card as VoiceOver reads it: "Location: Dubai".
    static func spokenStatus(title: String, value: String) -> String {
        "\(title): \(value)"
    }

    // MARK: Accessibility identifiers

    enum Identifier {
        static let screen = "location.screen"
        static let statusCard = "location.status"
        static let statusTitle = "location.statusTitle"
        static let statusValue = "location.statusValue"
        static let changeLocation = "location.change"
        static let chooseLocation = "location.choose"
        static let close = "location.close"
        static let useCurrentLocation = "cityPicker.useCurrent"
        static let openSettings = "cityPicker.openSettings"
        static let searchMessage = "cityPicker.message"
        static let footer = "cityPicker.footer"
    }
}
