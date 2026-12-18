import Foundation

/// One row of the Settings root page. STUB: wrong defaults, so the tests
/// written first fail for the right reason. The real model follows.
enum SettingsRootRow: CaseIterable, Hashable {
    case home, notifications, windSpeed, appearance
    case feedback, version, privacyPolicy, locationPolicy, credits

    var title: String { "" }
    var symbol: String { "" }
    var accessibilityIdentifier: String? { nil }
    var page: SettingsPage? { nil }
    var accessory: SettingsRowAccessory { .none }
}

/// The glyph drawn at a row's trailing edge. STUB.
enum SettingsRowAccessory: Equatable {
    case none, chevron, externalLink

    var symbol: String? { nil }
}

/// A page pushed from the Settings root. STUB.
enum SettingsPage: Hashable, CaseIterable {
    case home, notifications, windSpeed, feedback, locationPolicy, credits

    var title: String { "" }
}

/// The root page's cards, top to bottom. STUB.
enum SettingsRootLayout {
    static let cards: [[SettingsRootRow]] = []
}
