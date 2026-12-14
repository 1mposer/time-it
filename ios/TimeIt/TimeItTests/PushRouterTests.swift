import XCTest
@testable import TimeIt

/// Push receipt routing. The detector payload's custom keys land at the ROOT
/// of userInfo beside "aps" (apns2 `data:` merge) — pinned here.
@MainActor
final class PushRouterTests: XCTestCase {

    func testPerfectWindowPayloadFocusesTheNamedActivity() {
        let router = PushRouter()

        router.handle(userInfo: ["aps": ["alert": ["title": "Perfect Cycling window"]],
                                 "type": "perfectWindow",
                                 "activityId": "cycling",
                                 "bucketDate": "2026-08-17"])

        XCTAssertEqual(router.focusActivityId, "cycling")
    }

    func testDigestPayloadJustOpensTheDashboard() {
        let router = PushRouter()

        // The shape the server's daily digest sends: its own type, no activityId.
        router.handle(userInfo: ["aps": ["alert": ["title": "Daily Report"]],
                                 "type": "dailyDigest"])

        XCTAssertNil(router.focusActivityId, "default open — no deeper routing in v1")

        router.handle(userInfo: ["aps": ["alert": ["title": "Daily Report"]]])

        XCTAssertNil(router.focusActivityId, "a payload with no type at all opens the same way")
    }

    func testUnknownTypeOrMissingActivityIdIsIgnored() {
        let router = PushRouter()

        router.handle(userInfo: ["type": "somethingElse", "activityId": "cycling"])
        XCTAssertNil(router.focusActivityId)

        router.handle(userInfo: ["type": "perfectWindow"])
        XCTAssertNil(router.focusActivityId)
    }
}
