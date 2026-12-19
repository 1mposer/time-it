import Foundation
import UIKit

/// A geocoded place the user chose as home. When set, the dashboard fetches
/// for these coords instead of GPS.
struct SavedLocation: Codable, Equatable {
    var name: String
    var lat: Double
    var lon: Double
    /// Disambiguation shown in the city picker ("Ontario, Canada"). Optional
    /// so previously persisted values still decode. Participates in the
    /// synthesized Equatable like every field — the home-change refetch
    /// sink's removeDuplicates relies on this.
    var region: String? = nil
}

/// The wind-speed display unit (#26). The wire, every stored threshold and
/// the slider's km/h table never change — conversion happens only where a
/// value is rendered or typed (`HourlyWeather.formatted`, `HeaderView`,
/// `ThresholdSlider`).
enum WindSpeedUnit: String, CaseIterable, Identifiable {
    case kmh
    case knots
    /// Fresh-eyes row 14a (owner 2026-11-12) — display-only like knots.
    case mph

    var id: String { rawValue }

    /// Chip / label suffix in the app's unit dialect ("13 km/h", "7 kn", "8 mph").
    var label: String {
        switch self {
        case .kmh: return "km/h"
        case .knots: return "kn"
        case .mph: return "mph"
        }
    }

    /// Settings row copy.
    var displayName: String {
        switch self {
        case .kmh: return "km/h"
        case .knots: return "Knots"
        case .mph: return "mph"
        }
    }

    /// Multiply a km/h value by this to get the display value (1 kn = 1.852
    /// km/h and 1 mph = 1.609344 km/h, both exact).
    var factorFromKmh: Double {
        switch self {
        case .kmh: return 1
        case .knots: return 1 / 1.852
        case .mph: return 1 / 1.609344
        }
    }

    func fromKmh(_ kmh: Double) -> Double { kmh * factorFromKmh }
    func toKmh(_ value: Double) -> Double { value / factorFromKmh }
}

/// The app's two appearances (owner ruling 2026-11-11: no "System" mode —
/// the first launch seeds the choice from the system, after that the stored
/// choice rules). Both share the accent.
enum AppAppearance: String, CaseIterable, Identifiable {
    case light
    case dark

    var id: String { rawValue }

    var opposite: AppAppearance { self == .light ? .dark : .light }

    /// The seed at first launch: dark only when the system is dark.
    init(systemStyle: UIUserInterfaceStyle) {
        self = systemStyle == .dark ? .dark : .light
    }

    var interfaceStyle: UIUserInterfaceStyle { self == .dark ? .dark : .light }
}

/// User preferences that aren't the activity list: the optional home location
/// plus the last-resolved cache. Persists locally; no cloud sync.
@MainActor
final class PreferencesStore: ObservableObject {
    static let shared: PreferencesStore = {
        #if DEBUG
        // UITEST_RESET for the keys added by Lane B 2026-11-11 (the rest are
        // cleared in TimeItApp.init); the singleton is first touched after
        // App.init, so this still runs before anything reads them.
        if ProcessInfo.processInfo.arguments.contains("UITEST_RESET") {
            UserDefaults.standard.removeObject(forKey: appearanceKey)
            UserDefaults.standard.removeObject(forKey: pushCalloutRestingKey)
            UserDefaults.standard.removeObject(forKey: openingSeenKey)
            UserDefaults.standard.removeObject(forKey: exploreModeKey)
        }
        #endif
        return PreferencesStore()
    }()

    static let homeLocationKey = "homeLocation"
    static let windSpeedUnitKey = "windSpeedUnit"
    static let lastResolvedLocationKey = "lastResolvedLocation"
    static let pushCalloutDismissedKey = "pushCalloutDismissed"
    static let timezoneWarnedHomeKey = "timezoneWarnedHome"
    static let collapsedCardsKey = "collapsedCards"
    static let appearanceKey = "appearance"
    static let pushCalloutRestingKey = "pushCalloutResting"
    static let openingSeenKey = "openingSeen"
    static let exploreModeKey = "exploreModeActivities"

    /// nil = follow the device location (then the last-resolved cache).
    @Published var homeLocation: SavedLocation? {
        didSet { persist(homeLocation, key: Self.homeLocationKey) }
    }

    /// The location the most recent successful rating actually used. Read
    /// only when home and GPS are both unavailable — real data the user has
    /// seen before beats an empty dashboard. Clearing home does NOT clear
    /// this.
    @Published var lastResolvedLocation: SavedLocation? {
        didSet { persist(lastResolvedLocation, key: Self.lastResolvedLocationKey) }
    }

    /// Retired (owner, 2026-12-18): the callout and its "Don't show again"
    /// are gone and nothing reads this to hide the bell, which now lives in
    /// the floating "+" and shows whenever notifications are off. The stored
    /// value stays so existing installs and the erase flow keep their keys.
    @Published var pushCalloutDismissed: Bool {
        didSet { defaults.set(pushCalloutDismissed, forKey: Self.pushCalloutDismissedKey) }
    }

    /// Retired with the callout (owner, 2026-12-18); nothing reads it.
    @Published var pushCalloutResting: Bool {
        didSet { defaults.set(pushCalloutResting, forKey: Self.pushCalloutRestingKey) }
    }

    /// Light or dark — nil only until the first launch seeds it from the
    /// system (`seedAppearanceIfNeeded`). The header button and the Settings
    /// segment both read and write this one value; `AppearanceController`
    /// applies it to the window.
    @Published var appearance: AppAppearance? {
        didSet { defaults.set(appearance?.rawValue, forKey: Self.appearanceKey) }
    }

    /// The home whose different-clock alert was acknowledged — warned once
    /// per chosen home, not per fetch or per launch.
    @Published var timezoneWarnedHome: SavedLocation? {
        didSet { persist(timezoneWarnedHome, key: Self.timezoneWarnedHomeKey) }
    }

    /// Wind-speed display unit (#26) — default km/h, the wire unit.
    @Published var windSpeedUnit: WindSpeedUnit {
        didSet { defaults.set(windSpeedUnit.rawValue, forKey: Self.windSpeedUnitKey) }
    }

    /// Dashboard cards whose week-dot row the chevron hid (spec 05, owner
    /// ruling 2026-10-02 — remembered per card across launches). Empty =
    /// every card expanded, the natural state.
    @Published var collapsedCardIds: Set<String> {
        didSet { persist(collapsedCardIds, key: Self.collapsedCardsKey) }
    }

    /// The full opening has played once (owner ruling Q2b, 2026-11-12):
    /// every later cold launch is a plain fade. Stamped when the first
    /// opening hands over to the app (run out or tapped through).
    @Published var hasSeenOpening: Bool {
        didSet { defaults.set(hasSeenOpening, forKey: Self.openingSeenKey) }
    }

    /// Activities whose detail hero rests on Explore (lane RETHINK — the
    /// Report / Explore switch, remembered per Activity; default Report).
    @Published private(set) var exploreModeIds: Set<String> {
        didSet { persist(exploreModeIds, key: Self.exploreModeKey) }
    }

    func heroMode(for activityId: String) -> HeroMode {
        exploreModeIds.contains(activityId) ? .explore : .report
    }

    func setHeroMode(_ mode: HeroMode, for activityId: String) {
        switch mode {
        case .explore: exploreModeIds.insert(activityId)
        case .report: exploreModeIds.remove(activityId)
        }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        homeLocation = Self.load(Self.homeLocationKey, from: defaults)
        lastResolvedLocation = Self.load(Self.lastResolvedLocationKey, from: defaults)
        pushCalloutDismissed = defaults.bool(forKey: Self.pushCalloutDismissedKey)
        pushCalloutResting = defaults.bool(forKey: Self.pushCalloutRestingKey)
        appearance = defaults.string(forKey: Self.appearanceKey).flatMap(AppAppearance.init(rawValue:))
        timezoneWarnedHome = Self.load(Self.timezoneWarnedHomeKey, from: defaults)
        windSpeedUnit = defaults.string(forKey: Self.windSpeedUnitKey)
            .flatMap(WindSpeedUnit.init(rawValue:)) ?? .kmh
        collapsedCardIds = Self.load(Self.collapsedCardsKey, from: defaults) ?? []
        hasSeenOpening = defaults.bool(forKey: Self.openingSeenKey)
        exploreModeIds = Self.load(Self.exploreModeKey, from: defaults) ?? []
    }

    /// First launch only: adopt the system's appearance; a stored choice wins.
    func seedAppearanceIfNeeded(systemStyle: UIUserInterfaceStyle) {
        guard appearance == nil else { return }
        appearance = AppAppearance(systemStyle: systemStyle)
    }

    /// The header button: switch to the opposite of what is showing.
    func toggleAppearance(showing: AppAppearance) {
        appearance = showing.opposite
    }

    /// The card chevron: hide ↔ show this card's week-dot row.
    func toggleCardCollapsed(_ id: String) {
        if collapsedCardIds.contains(id) {
            collapsedCardIds.remove(id)
        } else {
            collapsedCardIds.insert(id)
        }
    }

    /// Forgets the chevron state of deleted Activities — called with the
    /// store's live ids whenever the activity list changes.
    func pruneCollapsedCards(keeping ids: Set<String>) {
        let kept = collapsedCardIds.intersection(ids)
        if kept != collapsedCardIds { collapsedCardIds = kept }
        let explore = exploreModeIds.intersection(ids)
        if explore != exploreModeIds { exploreModeIds = explore }
    }

    /// "Delete my data" (owner ruling 29): the home location, the last
    /// resolved location, the home the clock warning remembers (a copy of a
    /// home), and the per-Activity card state. Units, Appearance and the
    /// one-time UI markers are display settings and are kept. Each key is
    /// removed from storage, not left holding an empty value. This is the
    /// preferences' part of the erase only: the town name of the phone's own
    /// position is erased by `CurrentTownNameResolver.eraseAll()`.
    func eraseUserData() {
        homeLocation = nil
        lastResolvedLocation = nil
        timezoneWarnedHome = nil
        collapsedCardIds = []
        exploreModeIds = []
        // The two sets' didSet persists an encoded empty set — remove the
        // keys so nothing of them is left behind.
        defaults.removeObject(forKey: Self.collapsedCardsKey)
        defaults.removeObject(forKey: Self.exploreModeKey)
    }

    private static func load<Value: Decodable>(_ key: String, from defaults: UserDefaults) -> Value? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    private func persist<Value: Encodable>(_ value: Value?, key: String) {
        if let value, let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}
