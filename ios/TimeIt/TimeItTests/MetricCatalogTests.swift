import XCTest
@testable import TimeIt

/// Client-side static metric catalog: a hand-maintained mirror of the backend
/// LIVE set behind the MetricCatalogProviding swap seam, until
/// GET /api/v1/metrics lands (its ADR is unwritten; 0006 is the push ADR).
/// The set below is a hand copy too: it fails only when the Swift catalog is
/// edited, and stays green if the server's live set changes. It is not a
/// cross-check of the server.
final class MetricCatalogTests: XCTestCase {

    /// LIVE_METRICS in src/weather/metricCatalog.js, copied by hand — keep
    /// it in step with that file yourself; nothing here reads it. The app
    /// offers all of them but `dustAlert`: the forecast data has no dust
    /// reading, so it is not offered.
    private let backendLiveSet: Set<String> = [
        "temp", "humidity", "windSpeed", "rainFall", "cloudCover",
        "visibility", "uV", "moon", "dustAlert",
    ]
    private let notOfferedSet: Set<String> = ["dustAlert"]

    private let comingSoonSet: Set<String> = [
        "darkness", "douglasScale", "swellHeight", "swellLength", "tide", "seaWarning",
    ]

    private let catalog = StaticMetricCatalog()

    func testCatalogKeysAreExactlyTheBackendLiveSet() {
        XCTAssertEqual(Set(catalog.metrics.map(\.key)), backendLiveSet.subtracting(notOfferedSet),
                       "the Swift catalog must match the hand copy of LIVE_METRICS above, minus dust")
        XCTAssertEqual(catalog.metrics.count, 8, "no duplicate keys")
    }

    func testNoComingSoonKeyIsOffered() {
        for descriptor in catalog.metrics {
            XCTAssertFalse(comingSoonSet.contains(descriptor.key),
                           "\(descriptor.key) is coming-soon — offering it guarantees an atomic 400")
        }
    }

    func testEveryEntryHasAManifestIconAndDisplayName() {
        let manifestIcons: [String: String] = [
            "temp": "thermometer.medium",
            "windSpeed": "wind",
            "rainFall": "cloud.rain.fill",
            "uV": "sun.max.fill",
            "cloudCover": "cloud.fill",
            "humidity": "humidity.fill",
            "visibility": "eye.fill",
            "moon": "moon.stars.fill",
        ]
        for descriptor in catalog.metrics {
            XCTAssertEqual(descriptor.iconSymbol, manifestIcons[descriptor.key],
                           "\(descriptor.key) icon must come from the manifest")
            XCTAssertFalse(descriptor.displayName.isEmpty)
        }
    }

    func testKindsMatchTheContract() {
        func kind(_ key: String) -> MetricKind? {
            catalog.metrics.first { $0.key == key }?.kind
        }
        XCTAssertNil(kind("dustAlert"), "dustAlert, the one on/off reading, is not offered")
        XCTAssertEqual(kind("moon"), .displayOnly, "moon is display-only in #5b — no threshold UI")
        for key in ["temp", "humidity", "windSpeed", "rainFall", "cloudCover", "visibility", "uV"] {
            XCTAssertEqual(kind(key), .numeric, "\(key) takes min/max bounds")
        }
    }

    func testNoMetricIsProToday() {
        for descriptor in catalog.metrics {
            XCTAssertFalse(descriptor.pro, "\(descriptor.key): no LIVE metric is Pro-gated (Pro deferred, §8)")
        }
    }

    func testNumericMetricsCarryEditorRanges() {
        for descriptor in catalog.metrics where descriptor.kind == .numeric {
            XCTAssertNotNil(descriptor.range, "\(descriptor.key) needs slider/stepper bounds for the editor")
        }
    }

    /// Written out, not re-derived from `kind`: the moon phase is the one
    /// display-only metric (the server rejects a threshold on it), and every
    /// number can be judged.
    func testOnlyTheMoonPhaseCannotBeThresholded() {
        let thresholdableKeys = Set(catalog.metrics.filter(\.isThresholdable).map(\.key))

        XCTAssertEqual(thresholdableKeys, ["temp", "humidity", "windSpeed", "rainFall", "cloudCover",
                                           "visibility", "uV"])
        XCTAssertFalse(catalog.metrics.first { $0.key == "moon" }?.isThresholdable ?? true)
    }
}
