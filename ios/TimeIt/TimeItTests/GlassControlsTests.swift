import XCTest
@testable import TimeIt

/// The glass controls slice (owner ruling 2026-11-04): every glass control
/// is at least the HIG 44pt target, and the cap state dims to half strength.
final class GlassControlsTests: XCTestCase {

    func testGlassCapsulesAreTheHIGMinimumTarget() {
        XCTAssertEqual(GlassCapsule.height, 44, "a primary glass capsule is its own 44pt target")
    }

    func testHeaderGearIsA44ptGlassCircle() {
        // Deliberate value pin: owner ruling 2026-11-04 (glass controls).
        XCTAssertEqual(HeaderView.gearDiameter, 44, "the header gear grew from 34pt to the HIG 44pt")
    }

    func testTheActivityLimitCapsuleDimsToHalf() {
        // Deliberate value pin: owner ruling 2026-11-04 (the cap state dims to half strength).
        XCTAssertEqual(GlassCapsule.disabledOpacity, 0.5)
    }

    // MARK: Mini edits (owner report 2026-11-05)

    func testTheHeaderGearIsClearGlassNotRegular() {
        XCTAssertEqual(HeaderView.gearGlassStyle, .clear,
                       "regular glass over the light band reads as a white disc")
    }

    func testTheAddCapsuleIsOneNotchSmaller() {
        // Deliberate value pin: owner tune 2026-11-05 (mini edits round 1: Add capsule 40pt inside a 44pt target).
        XCTAssertEqual(GlassCapsule.addHeight, 40, "the visible Add capsule drops from 44 to 40")
    }

    func testTheAddCapsuleKeepsThe44ptHitTarget() {
        // The visible capsule plus its padding above and below reaches the HIG 44.
        XCTAssertGreaterThanOrEqual(GlassCapsule.addHeight + 2 * GlassCapsule.addHitPadding, 44)
    }

    func testTheRevealSpringIsCriticallyDamped() {
        // Deliberate value pin: owner tune 2026-11-05 (mini edits round 1: a 0.35 s no-bounce spring).
        // A tap throws nothing, so the reveal never overshoots.
        XCTAssertEqual(Theme.Motion.revealDuration, 0.35)
        XCTAssertEqual(Theme.Motion.revealBounce, 0)
    }
}
