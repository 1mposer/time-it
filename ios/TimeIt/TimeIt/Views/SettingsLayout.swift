import SwiftUI

/// The arrangement of the Settings root page (PR-076, owner-approved
/// frames). Pure, so `SettingsLayoutTests` pins order, wording, glyphs and
/// destinations without a screen; `SettingsView` only draws it.

/// One row of the Settings root page.
enum SettingsRootRow: CaseIterable, Hashable {
    case home, notifications, windSpeed, appearance
    case feedback, version, privacyPolicy, locationPolicy, credits

    /// The row's name. Only Feedback, Location Policy and Credits are new
    /// words; the rest are today's.
    var title: String {
        switch self {
        case .home: return "Home"
        case .notifications: return "Notifications"
        case .windSpeed: return "Wind speed"
        case .appearance: return "Appearance"
        case .feedback: return "Feedback"
        case .version: return "Version"
        case .privacyPolicy: return "Privacy Policy"
        case .locationPolicy: return "Location Policy"
        case .credits: return "Credits"
        }
    }

    /// The row's SF Symbol (round-2 report, section A).
    var symbol: String {
        switch self {
        case .home: return "house"
        case .notifications: return "bell"
        case .windSpeed: return "wind"
        case .appearance: return "circle.lefthalf.filled"
        case .feedback: return "bubble.left"
        case .version: return "info.circle"
        case .privacyPolicy: return SettingsCopy.privacyPolicySymbol
        case .locationPolicy: return SettingsCopy.locationPolicySymbol
        case .credits: return "doc.text"
        }
    }

    /// How tests find the row. Today's identifiers are kept; the rows that
    /// now open a page get one of their own. The Appearance row has none
    /// because the segment inside it already carries `settings.appearance`.
    var accessibilityIdentifier: String? {
        switch self {
        case .home: return "settings.row.home"
        case .notifications: return "settings.row.notifications"
        case .windSpeed: return "settings.row.windSpeed"
        case .appearance: return nil
        case .feedback: return "settings.row.feedback"
        case .version: return "settings.version"
        case .privacyPolicy: return "settings.privacyPolicy"
        case .locationPolicy: return "settings.row.locationPolicy"
        case .credits: return "settings.row.credits"
        }
    }

    /// The page the row pushes, or nil for a row that opens nothing inside
    /// Settings. Home pushes the Location screen as a page (owner, 19 December).
    var page: SettingsPage? {
        switch self {
        case .home: return .location
        case .notifications: return .notifications
        case .windSpeed: return .windSpeed
        case .feedback: return .feedback
        case .locationPolicy: return .locationPolicy
        case .credits: return .credits
        case .appearance, .version, .privacyPolicy: return nil
        }
    }

    /// The glyph at the row's trailing edge.
    var accessory: SettingsRowAccessory {
        switch self {
        case .privacyPolicy: return .externalLink
        case .appearance, .version: return .noAccessory
        case .home, .notifications, .windSpeed, .feedback, .locationPolicy, .credits: return .chevron
        }
    }
}

/// The glyph drawn at a row's trailing edge.
enum SettingsRowAccessory: Equatable {
    /// A plain value row. Not called `none`: that clashes with `Optional.none`.
    case noAccessory
    /// The row opens a page inside Settings.
    case chevron
    /// The row opens a web page outside the app.
    case externalLink

    var symbol: String? {
        switch self {
        case .noAccessory: return nil
        case .chevron: return "chevron.right"
        case .externalLink: return "arrow.up.right"
        }
    }
}

/// A page pushed from the Settings root.
enum SettingsPage: Hashable, CaseIterable {
    case notifications
    case windSpeed
    case feedback
    case locationPolicy
    case credits
    /// The Location screen as a page of Settings (the Home row). From the
    /// main screen's top line the same screen is a sheet instead.
    case location

    var title: String {
        switch self {
        case .location: return LocationScreenCopy.screenTitle
        case .notifications: return SettingsRootRow.notifications.title
        case .windSpeed: return SettingsRootRow.windSpeed.title
        case .feedback: return SettingsRootRow.feedback.title
        case .locationPolicy: return SettingsRootRow.locationPolicy.title
        case .credits: return SettingsRootRow.credits.title
        }
    }
}

/// When the pages pushed on Settings change.
enum SettingsNavigation {
    /// True when the Location page was left: it was on the stack before and
    /// is not after. Covering it with the city search does not change the
    /// stack, so that is never a leave.
    static func leftTheLocationPage(pagesBefore: [SettingsPage], pagesAfter: [SettingsPage]) -> Bool {
        pagesBefore.contains(.location) && !pagesAfter.contains(.location)
    }
}

/// The root page's cards, top to bottom. "Delete my data" is drawn after
/// them as its own card.
enum SettingsRootLayout {
    static let cards: [[SettingsRootRow]] = [
        [.home],
        [.notifications, .windSpeed, .appearance],
        [.feedback, .version, .privacyPolicy, .locationPolicy, .credits],
    ]
}

/// The hand-built Settings cards' measures (owner ruling 2026-12-18: card
/// gap 16, the shine built by hand).
enum SettingsLayoutMetrics {
    static let cardGap: CGFloat = RethinkLayout.gap
    /// Where a divider starts: under the row's words when the glyph sits
    /// beside them, at the row's own inset when the row is stacked.
    /// `iconColumnWidth` is the scaled column the rows draw (24 at Large).
    static func dividerLeadingInset(rowIsStacked: Bool, iconColumnWidth: CGFloat) -> CGFloat {
        if rowIsStacked { return RethinkLayout.inset }
        return RethinkLayout.inset + iconColumnWidth + RethinkLayout.Grid.x3
    }

    /// The height of the switch drawn in the approved frames (the classic
    /// iOS switch). From iOS 26 the system's switch is shorter (28), so the
    /// row keeps the drawn height on its own.
    static let drawnSwitchHeight: CGFloat = 31

    /// The Notifications switch row: the row padding above and below the
    /// drawn switch, 14 + 31 + 14 = 59, as the frames draw it.
    static let switchRowHeight: CGFloat = Theme.Spacing.lg + drawnSwitchHeight + Theme.Spacing.lg
}
