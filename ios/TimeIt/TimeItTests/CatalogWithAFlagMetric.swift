@testable import TimeIt

/// The app's metric list plus one made-up on/off reading. The app offers no
/// on/off reading today (Dust Alert was the only one, and it is no longer
/// offered), but the editor, validation and summary code for one is still
/// shipped, so its tests run against this list instead.
struct CatalogWithAFlagMetric: MetricCatalogProviding {
    static let flagKey = "testFlag"

    static let flag = MetricDescriptor(key: flagKey, displayName: "Test Flag", unit: "",
                                       iconSymbol: "flag.fill", kind: .flag, pro: false,
                                       range: nil, shortName: "Flag")

    var metrics: [MetricDescriptor] { StaticMetricCatalog().metrics + [Self.flag] }
}
