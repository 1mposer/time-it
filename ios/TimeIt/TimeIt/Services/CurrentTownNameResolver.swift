import Foundation

/// The town's name for the phone's own position, shown at the top of the
/// main screen in place of "Current location".
///
/// - Looks up at most once per rounded position (2 decimal places, the same
///   rounding the app sends the server): a position already answered is
///   served from memory, and a lookup that failed is not repeated until the
///   next launch, so a stuck geocoder is never hammered.
/// - Keeps the last good name on disk with the rounded position it belongs
///   to, so the next launch shows it at once instead of waiting for a lookup.
/// - Changes only the label. It never touches a forecast or notification
///   request.
/// - "Delete my data" empties it (`eraseAll`), and an answer to a lookup
///   that started before the erase is dropped, not saved.
@MainActor
final class CurrentTownNameResolver {
    static let storageKey = "currentTownName"

    private struct SavedTown: Codable, Equatable {
        let positionKey: String
        let name: String
    }

    private let lookup: PlaceNameLooking
    private let defaults: UserDefaults
    private var namesByPositionKey: [String: String] = [:]
    /// Positions already sent to the geocoder this launch (answered, failed
    /// or still waiting) — the "at most once" memory.
    private var positionKeysAlreadyLookedUp: Set<String> = []
    /// Counts the erases. A lookup notes it before asking the geocoder and
    /// keeps its answer only when no erase happened while it waited.
    private var eraseCount = 0

    init(lookup: PlaceNameLooking, defaults: UserDefaults = .standard) {
        self.lookup = lookup
        self.defaults = defaults
    }

    /// The production resolver: Apple's reverse geocoder, saved in standard
    /// UserDefaults. One instance, so the main screen that names the town and
    /// "Delete my data" that erases it hold the same names.
    static let shared = CurrentTownNameResolver(lookup: AppleReverseGeocoder())

    /// The rounded position a name belongs to ("25.20,55.27").
    static func positionKey(latitude: Double, longitude: Double) -> String {
        ForecastCache.key(lat: latitude, lon: longitude)
    }

    /// A name already known for this position — answered earlier this
    /// launch, or saved by an earlier launch — without any lookup.
    func knownName(latitude: Double, longitude: Double) -> String? {
        let positionKey = Self.positionKey(latitude: latitude, longitude: longitude)
        if let name = namesByPositionKey[positionKey] { return name }
        guard let saved = savedTown(), saved.positionKey == positionKey else { return nil }
        return saved.name
    }

    /// The town's name for the position: a known name straight away, else
    /// one lookup. Nil while that lookup is running (the caller that started
    /// it gets the answer), after it failed, and for a place with no town.
    func townName(latitude: Double, longitude: Double) async -> String? {
        if let known = knownName(latitude: latitude, longitude: longitude) { return known }
        let positionKey = Self.positionKey(latitude: latitude, longitude: longitude)
        guard positionKeysAlreadyLookedUp.insert(positionKey).inserted else { return nil }

        // The geocoder sees the rounded position, never the exact fix.
        let roundedLatitude = WireCoordinate.rounded(latitude)
        let roundedLongitude = WireCoordinate.rounded(longitude)
        let eraseCountBeforeTheLookup = eraseCount
        let answer = try? await lookup.townName(latitude: roundedLatitude, longitude: roundedLongitude)
        // The person deleted their data while the geocoder answered: the
        // answer belongs to the erased data and is not kept.
        guard eraseCount == eraseCountBeforeTheLookup, let answer else { return nil }
        let name = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        namesByPositionKey[positionKey] = name
        save(SavedTown(positionKey: positionKey, name: name))
        return name
    }

    /// "Delete my data": the saved name leaves storage and every name and
    /// lookup memory of this launch is forgotten, so the next fix is looked
    /// up again as on a first launch.
    func eraseAll() {
        eraseCount += 1
        namesByPositionKey = [:]
        positionKeysAlreadyLookedUp = []
        defaults.removeObject(forKey: Self.storageKey)
    }

    private func savedTown() -> SavedTown? {
        defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode(SavedTown.self, from: $0) }
    }

    private func save(_ town: SavedTown) {
        defaults.set(try? JSONEncoder().encode(town), forKey: Self.storageKey)
    }
}
