import XCTest
@testable import TimeIt

/// The UITEST_SEED_AT_CAP list must really be a full list: exactly the soft
/// cap, every id distinct (the store and the request key on it), and every
/// Activity live, so the dashboard shows a card for each.
@MainActor
final class UITestSeedAtCapTests: XCTestCase {

    func testTheAtCapSeedHoldsExactlyTheSoftCap() {
        XCTAssertEqual(PreviewFixtures.activitiesAtSoftCap.count, ActivityStore.softCap)
    }

    func testTheAtCapSeedIdsAreDistinct() {
        let activityIds = PreviewFixtures.activitiesAtSoftCap.map(\.id)
        XCTAssertEqual(Set(activityIds).count, activityIds.count)
    }

    func testTheAtCapSeedIsAllLiveAndStartsWithTheLiveSeed() {
        let activities = PreviewFixtures.activitiesAtSoftCap
        XCTAssertTrue(activities.allSatisfy { !$0.isDormant })
        XCTAssertEqual(activities.prefix(2).map(\.id), ["cycling", "fishing-lite"])
    }

    func testAStoreLoadedFromTheAtCapSeedIsAtTheCap() throws {
        let defaults = PreviewFixtures.ephemeralDefaults()
        let encodedActivities = try JSONEncoder().encode(PreviewFixtures.activitiesAtSoftCap)
        defaults.set(encodedActivities, forKey: ActivityStore.storageKey)
        let store = ActivityStore(defaults: defaults)
        XCTAssertEqual(store.activities.count, ActivityStore.softCap)
        XCTAssertTrue(store.isAtCap)
    }
}
