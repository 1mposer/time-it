import CoreLocation
import Foundation

/// Seam for "what town is this position in?": the real conformer asks
/// Apple's reverse geocoder; tests inject a fake so no test touches the
/// network. Returns nil when the place has no town name.
protocol PlaceNameLooking {
    func townName(latitude: Double, longitude: Double) async throws -> String?
}

/// The system reverse geocoder (CLGeocoder). The only part of the app that
/// sends a position to Apple's geocoding service — and only the position
/// rounded to 2 decimal places (about 1 km), the same rounding the app
/// already applies before it talks to the Time it server.
struct AppleReverseGeocoder: PlaceNameLooking {
    func townName(latitude: Double, longitude: Double) async throws -> String? {
        let placemarks = try await CLGeocoder().reverseGeocodeLocation(
            CLLocation(latitude: latitude, longitude: longitude))
        return Self.townName(locality: placemarks.first?.locality,
                             subAdministrativeArea: placemarks.first?.subAdministrativeArea)
    }

    /// The town only — never the street, region or country. A place the
    /// geocoder gives no town for (open country) falls back to its county or
    /// district; with neither, nil, and the header keeps "Current location".
    static func townName(locality: String?, subAdministrativeArea: String?) -> String? {
        for candidate in [locality, subAdministrativeArea] {
            let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }
}
