import XCTest
@testable import TimeIt

/// The first-launch hero rests at eye level (build 10 POLISH item 2); the
/// card list rests 24 below the header (owner, 18 December 2026).
final class DashboardLayoutTests: XCTestCase {
    typealias L = DashboardLayout

    /// iPhone 17 Pro: 62pt top safe area.
    private let safeTop: CGFloat = 62

    func testTheFirstLaunchCapsuleSitsTwelveAboveItsBuild9Spot() {
        // Build 9's empty-state header ended at 127; the hero padded 84.
        // Eye level moved up 12 after the owner's phone check (2026-11-12),
        // so the capsule rides up with the first card.
        XCTAssertEqual(L.firstLaunchHeroTop(headerBottom: 127, safeTop: safeTop), 72)
    }

    func testTheFirstLaunchCapsuleSitsAtEyeLevel() {
        // The capsule's glass top, from the hero's own geometry.
        let emptyHeader: CGFloat = 127
        let capsuleTop = emptyHeader + L.firstLaunchListPadding
            + L.firstLaunchHeroTop(headerBottom: emptyHeader, safeTop: safeTop)
            + L.firstLaunchHeroPadding + GlassCapsule.addHitPadding
        XCTAssertEqual(capsuleTop, safeTop + L.eyeLevel)
    }

    func testTheCardListStartsTwentyFourBelowTheHeader() {
        // Owner, 18 December 2026: the first card is 24 below the header, in
        // light and dark, whatever the header's height (three town-name
        // lengths change it).
        XCTAssertEqual(L.cardListTopInset, 24)
    }

    func testTheCardListsTopInsetHasOneHome() {
        XCTAssertEqual(L.cardListTopInset, Theme.Spacing.listBelowHeader)
    }

    func testATallHeaderNeverPushesTheFirstLaunchHeroFurtherDown() {
        // AX text: the header already ends past eye level.
        XCTAssertEqual(L.firstLaunchHeroTop(headerBottom: 400, safeTop: safeTop), 0)
    }
}
