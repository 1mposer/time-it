import Foundation

/// A full `POST /api/v1/rating` response, produced by the real server route,
/// weather module and engine — not hand-written, and not a live capture.
///
/// The server suite builds it offline: the only fake is the weather
/// provider, which answers a provider-shaped payload made from the hour
/// values of a real Dubai capture (2026-07-12, 166 hours, 118 of them after
/// dark). `tests/server/sharedClientFixtures.test.js` regenerates the
/// response on every `npm test` and fails unless it still matches the
/// committed file byte for byte, so this fixture cannot go stale while the
/// server moves on. Files, in the repo's `tests/fixtures/server-route-response/`:
/// `request.json` (two window-less Activities, Cycling and Fishing Lite),
/// `provider-payload.json`, and `response.json` (what this reads).
///
/// Read from the repo checkout at test time (the simulator can read the
/// host's files, as InfoPlistTests does), so both suites share one file.
enum ServerRouteResponse {
    static let hourCount = 166

    static let fileURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // TimeItTests
        .deletingLastPathComponent() // ios/TimeIt
        .deletingLastPathComponent() // ios
        .deletingLastPathComponent() // the repo root
        .appendingPathComponent("tests/fixtures/server-route-response/response.json")

    /// The response text. Empty when the file cannot be read, which makes
    /// every test that decodes it fail loudly rather than crash the run.
    static let json: String = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
}
