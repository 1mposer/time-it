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

    /// The About row's privacy policy page. PLACEHOLDER until the owner's
    /// page is live: the app target's "Block archive on placeholder privacy
    /// URL" build phase fails a Release archive while this line still holds the
    /// placeholder host (a plain build is unaffected).
    static let privacyPolicyURL = URL(string: "https://privacy-policy.placeholder.invalid/time-it")!

    /// The privacy row's glyph, beside the feedback rows' glyphs.
    static let privacyPolicySymbol = "hand.raised"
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
