import Foundation
@testable import TimeIt

/// The request bodies the shipped client sends, as the server suite holds
/// them (`tests/fixtures/build11-wire/`): its build-11 test runs every file
/// there through the real validators and routes. Read from the repo checkout
/// at test time (the simulator can read the host's files, as InfoPlistTests
/// does), so the two suites share one copy and nothing is hand-copied.
enum SharedWireFixtures {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // TimeItTests
        .deletingLastPathComponent() // ios/TimeIt
        .deletingLastPathComponent() // ios
        .deletingLastPathComponent() // the repo root
        .appendingPathComponent("tests/fixtures/build11-wire")

    static func data(_ fileName: String) throws -> Data {
        try Data(contentsOf: directory.appendingPathComponent(fileName))
    }

    static func jsonObject(_ fileName: String) throws -> Any {
        try JSONSerialization.jsonObject(with: data(fileName))
    }

    /// Every key path in a JSON value, e.g. `activities[].thresholds.temp.min`
    /// — the shape of a body without its values, so a client body can be
    /// compared with a fixture by structure alone.
    static func keyPaths(of jsonValue: Any, under parentPath: String = "") -> Set<String> {
        if let object = jsonValue as? [String: Any] {
            var paths: Set<String> = []
            for (key, childValue) in object {
                let childPath = parentPath.isEmpty ? key : "\(parentPath).\(key)"
                paths.insert(childPath)
                paths.formUnion(keyPaths(of: childValue, under: childPath))
            }
            return paths
        }
        if let array = jsonValue as? [Any] {
            return array.reduce(into: Set<String>()) { paths, element in
                paths.formUnion(keyPaths(of: element, under: "\(parentPath)[]"))
            }
        }
        return []
    }
}

/// The two Activities of the build-11 fixtures (`rating.json`), as the app
/// stores them. Between them they carry every shape the wizard can author:
/// a min/max band (temp), one-sided bounds (windSpeed, rainFall, cloudCover),
/// a flag (dustAlert), optional and required thresholds, a same-day window
/// (6–10am), a wrapped night window (10pm–2am), and display-only metrics
/// (uV, moon, visibility: shown, not judged).
enum Build11Activities {
    static let morningRun = AuthoredActivity(
        id: "3F2504E0-4F89-41D3-9A0C-0305E82C3301",
        label: "Morning run with Sam — beach loop 🏃",
        iconSymbol: "figure.run",
        templateOrigin: nil,
        displayMetrics: ["temp", "windSpeed", "rainFall", "dustAlert", "uV"],
        thresholds: [
            "temp": Threshold(min: 18, max: 32, required: true),
            "windSpeed": Threshold(max: 25, required: false),
            "rainFall": Threshold(max: 2.5, required: true),
            "dustAlert": Threshold(required: true, type: "flag", forbidTrue: true),
        ],
        window: WindowSpec(startHour: 6, endHour: 10))

    static let stargazing = AuthoredActivity(
        id: "9B1DEB4D-3B7D-4BAD-9BDD-2B0D7B3DCB6D",
        label: "Stargazing",
        iconSymbol: "moon.stars.fill",
        templateOrigin: nil,
        displayMetrics: ["cloudCover", "humidity", "moon", "visibility"],
        thresholds: [
            "cloudCover": Threshold(max: 20, required: true),
            "humidity": Threshold(min: 10, max: 70, required: false),
        ],
        window: WindowSpec(startHour: 22, endHour: 2))

    /// Never sent: no confirmed Range yet, so it is left out of every body.
    static let dormantPadel = AuthoredActivity(
        id: "5D3C4E2A-1B0F-4A9E-8D7C-6B5A4F3E2D1C",
        label: "Padel",
        iconSymbol: "tennis.racket",
        templateOrigin: nil,
        displayMetrics: ["temp"],
        thresholds: ["temp": Threshold(min: 15, max: 35, required: true)],
        window: nil)

    /// The fixtures' full-precision home and push token.
    static let homeLatitude = 25.204849123456781
    static let homeLongitude = 55.270782854324096
    static let apnsToken = "8f3a0c1e4b7d4a2e8f6c1d2e3f4a5b6c9d0e1f2a3b4c5d6e7f8091a2b3c4d5e6"
    static let deviceId = "E621E1F8-C36C-495A-93FC-0C247A3E6E5F"
}
