import Foundation

/// Settings strings the fresh-eyes pass ruled (spec §3, owner 2026-11-12).
/// Pure, so SettingsCopyTests pins them without a view.
enum SettingsCopy {
    /// Under the Notifications switch (row 2a): what arrives, and when.
    static let notificationsFooter =
        "A morning summary of your best hours, and an alert when a Perfect window opens."

    /// The "Use current location" row's glyph (row 21a), aligned with the
    /// iconed "Set home location" row above it.
    static let useCurrentLocationSymbol = "location"

    /// The Privacy Policy row's page, the published policy (owner
    /// ruling 57). The app target's "Block archive on placeholder privacy
    /// URL" build phase still fails a Release archive if this line ever goes
    /// back to the old placeholder host (a plain build is unaffected).
    static let privacyPolicyURL = URL(string: "https://1mposer.github.io/time-it-site/privacy.html")!

    /// The privacy row's glyph.
    static let privacyPolicySymbol = "lock"

    /// The Credits page's provider credit (owner ruling 28): one plain,
    /// non-tappable row — no link out.
    static let weatherCredit = "Weather data by Meteosource"

    /// The Notifications row's value on the Settings root.
    static func notificationsValue(isOn: Bool) -> String { isOn ? "On" : "Off" }

    /// The Location Policy page's text: today's location paragraph, moved
    /// off the root page unchanged.
    static let locationPolicy =
        "Time it uses your home location when set, otherwise your device location. Without either, it shows the last place it rated — or asks you to pick one."

    /// The Location Policy page's glyph.
    static let locationPolicySymbol = "location"

    /// "Delete my data" (owner ruling 29). The confirmation alert carries no
    /// message line — the owner's default while that line is unanswered.
    static let deleteMyDataRow = "Delete my data"
    /// The "Delete my data" row's glyph.
    static let deleteMyDataSymbol = "trash"
    static let deleteConfirmationTitle = "Are you sure you want to delete all your data?"
    static let deleteConfirmationButton = "Delete"
    static let deleteCancelButton = "Cancel"
    /// Shown when the server did not confirm the erase. Nothing on the phone
    /// is deleted in either case; the message says what is known about the
    /// server's copy.
    static let deleteFailureTitle = "Couldn't delete your data"
    /// Only when the request provably never reached the server, or the
    /// server refused it (any answer but its 204).
    static let deleteFailureNothingDeletedMessage = "Check your connection and try again. Nothing was deleted."
    /// Every other failure (a timeout, a dropped connection): the server may
    /// already have erased, so the screen must not claim it did not.
    static let deleteFailureUnconfirmedMessage =
        "Time it couldn't confirm the deletion. Check your connection and try again."
    static let deleteFailureButton = "OK"
    /// Shown once the server confirmed the erase and the phone is wiped
    /// (owner ruling 48). Its OK closes Settings onto the first-launch screen.
    static let deleteSuccessTitle = "Your data has been deleted"
    static let deleteSuccessMessage = "It's been removed from this phone and from Time it's server."
    static let deleteSuccessButton = "OK"
}

/// Why the city picker opened. Nil (the dashboard CTA, "Set home location")
/// shows no reason line; the Notifications switch's detour does (row 2a).
enum CityPickerReason: Equatable {
    case notifications

    var headline: String {
        switch self {
        case .notifications: return "Pick a city so alerts know where to look."
        }
    }

    static func headline(for reason: CityPickerReason?) -> String? {
        reason?.headline
    }
}
