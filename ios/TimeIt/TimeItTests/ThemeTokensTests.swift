import SwiftUI
import UIKit
import XCTest
@testable import TimeIt

/// Every colour token resolves to the approved new-look value in BOTH modes
/// (pure black dark with neutral grey cards, iOS blue for actions and
/// selection, a shallow depth light in dark only; owner rulings 2026-12-14
/// and 2026-12-18). Resolved against a real trait collection, then compared
/// as 8-bit sRGB + alpha.
final class ThemeTokensTests: XCTestCase {

    private struct RGBA: Equatable, CustomStringConvertible {
        let hex: UInt32
        let alpha: Int  // percent
        var description: String { String(format: "#%06X @%d%%", hex, alpha) }
    }

    private func resolve(_ color: UIColor, _ style: UIUserInterfaceStyle) -> RGBA {
        let resolved = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(resolved.getRed(&r, green: &g, blue: &b, alpha: &a))
        func byte(_ v: CGFloat) -> UInt32 { UInt32((v * 255).rounded()) }
        return RGBA(hex: byte(r) << 16 | byte(g) << 8 | byte(b), alpha: Int((a * 100).rounded()))
    }

    private func assertToken(_ color: UIColor, light: UInt32, dark: UInt32,
                             lightAlpha: Int = 100, darkAlpha: Int = 100,
                             _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(resolve(color, .light), RGBA(hex: light, alpha: lightAlpha), "\(name) light", file: file, line: line)
        XCTAssertEqual(resolve(color, .dark), RGBA(hex: dark, alpha: darkAlpha), "\(name) dark", file: file, line: line)
    }

    func testSurfaceAndTextTokens() {
        typealias T = Theme.UIColors
        assertToken(T.appBackground, light: 0xf2f2f7, dark: 0x000000, "surface/background (pure black dark)")
        assertToken(T.cardBackground, light: 0xffffff, dark: 0x1c1c1e, "surface/card (neutral grey dark)")
        assertToken(T.primaryText, light: 0x1c1c1e, dark: 0xf2f2f7, "text/primary")
        assertToken(T.secondaryText, light: 0x8e8e93, dark: 0x98989f, "text/secondary")
        assertToken(T.onGradient, light: 0xffffff, dark: 0xffffff, "text/on-gradient")
        assertToken(T.onFill, light: 0xffffff, dark: 0xffffff, "text/on-fill (white on the blue fill)")
        assertToken(T.divider, light: 0x3c3c43, dark: 0xffffff, lightAlpha: 18, darkAlpha: 12, "separator (one value for page and card)")
        assertToken(T.timelineTrack, light: 0xf2f2f7, dark: 0x3a3a3c, "timeline/track")
    }

    func testRatingAndAccentTokens() {
        typealias T = Theme.UIColors
        // The rating colours are the weather's voice: untouched by the new look.
        assertToken(T.perfectGreen, light: 0x34c759, dark: 0x30d158, "rating/perfect")
        assertToken(T.ratingGood, light: 0xff9500, dark: 0xff9f0a, "rating/good")
        assertToken(T.badRed, light: 0xff3b30, dark: 0xff453a, "rating/bad")
        assertToken(T.blendYellow, light: 0xffbe0a, dark: 0xffbe0a, "rating/blend (same in both, intended)")
        assertToken(T.accentDestructive, light: 0xff3b30, dark: 0xff453a, "accent/destructive")
        // The accent is the iOS blue.
        assertToken(T.accentBrand, light: 0x007aff, dark: 0x0a84ff, "accent/brand (iOS blue)")
        assertToken(T.accentBrandFill, light: 0x007aff, dark: 0x0a84ff, "accent/brand-fill")
        assertToken(T.accentBrandPressed, light: 0x007aff, dark: 0x0a84ff, lightAlpha: 85, darkAlpha: 85, "accent pressed")
        assertToken(T.disabledFill, light: 0x787880, dark: 0x3a3a3c, lightAlpha: 20, darkAlpha: 100, "disabled fill (iOS fill grey)")
        assertToken(T.disabledLabel, light: 0x8e8e93, dark: 0x98989f, "disabled label")
        assertToken(T.accentTint, light: 0x007aff, dark: 0x0a84ff, lightAlpha: 18, darkAlpha: 16, "accent tint")
    }

    func testChipTokens() {
        typealias T = Theme.UIColors
        assertToken(T.chipText(.green), light: 0x1a7a35, dark: 0x30d158, "chip/green/text")
        assertToken(T.chipText(.orange), light: 0xb85c00, dark: 0xff9f0a, "chip/orange/text")
        assertToken(T.chipText(.red), light: 0xc0392b, dark: 0xff453a, "chip/red/text")
        assertToken(T.chipText(.neutral), light: 0x636366, dark: 0x98989f, "chip/neutral/text")
        assertToken(T.chipBackground(.green), light: 0x34c759, dark: 0x30d158, lightAlpha: 12, darkAlpha: 20, "chip/green/bg")
        assertToken(T.chipBackground(.orange), light: 0xff9500, dark: 0xff9f0a, lightAlpha: 12, darkAlpha: 20, "chip/orange/bg")
        assertToken(T.chipBackground(.red), light: 0xff3b30, dark: 0xff453a, lightAlpha: 12, darkAlpha: 20, "chip/red/bg")
        assertToken(T.chipBackground(.neutral), light: 0x8e8e93, dark: 0x98989f, lightAlpha: 12, darkAlpha: 20, "chip/neutral/bg")
    }

    /// The light hairline is drawn only in light; in dark the card edge
    /// (see `testCardSheenAndEdgeTokens`) replaces it, so the token is fully
    /// clear in dark.
    func testCardHairlineIsLightOnly() {
        assertToken(Theme.UIColors.cardHairline, light: 0x000000, dark: 0x000000,
                    lightAlpha: 6, darkAlpha: 0, "card hairline")
    }

    /// The SwiftUI tokens are the UIColor tokens — resolving the `Color`
    /// through an environment gives the same per-mode value.
    func testSwiftUIColorsFollowTheScheme() {
        var light = EnvironmentValues()
        light.colorScheme = .light
        var dark = EnvironmentValues()
        dark.colorScheme = .dark
        assertSame(Theme.cardBackground.resolve(in: dark), Color(hex: 0x1c1c1e).resolve(in: dark), "card dark")
        assertSame(Theme.cardBackground.resolve(in: light), Color(hex: 0xffffff).resolve(in: light), "card light")
        assertSame(Theme.primaryText.resolve(in: dark), Color(hex: 0xf2f2f7).resolve(in: dark), "text dark")
        assertSame(Theme.accentBrand.resolve(in: dark), Color(hex: 0x0a84ff).resolve(in: dark), "accent dark")
        assertSame(Theme.accentBrand.resolve(in: light), Color(hex: 0x007aff).resolve(in: light), "accent light")
    }

    /// `Color.Resolved` is linear sRGB — compare against a resolved hex
    /// rather than respelling the curve.
    private func assertSame(_ a: Color.Resolved, _ b: Color.Resolved, _ name: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        for (x, y) in [(a.red, b.red), (a.green, b.green), (a.blue, b.blue), (a.opacity, b.opacity)] {
            XCTAssertEqual(Double(x), Double(y), accuracy: 0.002, name, file: file, line: line)
        }
    }

    /// The melt's ground is surface/background resolved per mode.
    func testMeltGroundIsSurfaceBackground() {
        let env = EnvironmentValues()
        assertSame(Theme.Fade.ground(dark: true).resolve(in: env), Color(hex: 0x000000).resolve(in: env), "ground dark")
        assertSame(Theme.Fade.ground(dark: false).resolve(in: env), Color(hex: 0xf2f2f7).resolve(in: env), "ground light")
    }

    /// The one "no tint green" rule. The approved iOS greys are not strictly
    /// R = G = B (#1C1C1E carries a blue channel 2 higher), so the rule is that
    /// the green channel never sits above both red and blue.
    private func assertDoesNotLeanGreen(_ value: RGBA, _ name: String,
                                        file: StaticString = #filePath, line: UInt = #line) {
        let red = (value.hex >> 16) & 0xff, green = (value.hex >> 8) & 0xff, blue = value.hex & 0xff
        XCTAssertFalse(green > red && green > blue, "\(name) leans green: \(value)", file: file, line: line)
    }

    // MARK: Contrast floors (HIG 4.5:1 for text) — the ruled values must hold them

    private func luminance(_ c: RGBA) -> Double {
        func channel(_ v: UInt32) -> Double {
            let x = Double(v) / 255
            return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(c.hex >> 16 & 0xff) + 0.7152 * channel(c.hex >> 8 & 0xff) + 0.0722 * channel(c.hex & 0xff)
    }

    private func contrast(_ a: UIColor, _ b: UIColor, _ style: UIUserInterfaceStyle) -> Double {
        let la = luminance(resolve(a, style)), lb = luminance(resolve(b, style))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// Dark holds the 4.5:1 text floor for the accent. Light's iOS blue
    /// (#007AFF) is the approved value and reaches only 4.02 on a card and
    /// 3.60 on the page, so the light floor drops to 3:1 (WCAG non-text) by
    /// force of that value. Blue text does exist in light (the link-style
    /// buttons and capsule labels), at 3.60 on the page ground. A darker blue
    /// for text is a suggestion outside this spec; no colour changes here.
    func testAccentHoldsItsContrastFloorsInBothModes() {
        typealias T = Theme.UIColors
        XCTAssertGreaterThanOrEqual(contrast(T.accentBrand, T.cardBackground, .dark), 4.5, "accent on the dark card")
        XCTAssertGreaterThanOrEqual(contrast(T.accentBrand, T.appBackground, .dark), 4.5, "accent on the dark ground")
        XCTAssertGreaterThanOrEqual(contrast(T.accentBrand, T.timelineTrack, .dark), 3, "accent on the dark track")
        XCTAssertGreaterThanOrEqual(contrast(T.secondaryText, T.cardBackground, .dark), 4.5, "secondary on the dark card")
        for style in [UIUserInterfaceStyle.light, .dark] {
            XCTAssertGreaterThanOrEqual(contrast(T.accentBrand, T.cardBackground, style), 3, "accent glyph on card \(style.rawValue)")
            XCTAssertGreaterThanOrEqual(contrast(T.accentBrand, T.appBackground, style), 3, "accent glyph on ground \(style.rawValue)")
            // White on iOS blue is the system pairing; large-text floor.
            XCTAssertGreaterThanOrEqual(contrast(T.onFill, T.accentBrandFill, style), 3, "label on fill \(style.rawValue)")
            XCTAssertGreaterThanOrEqual(contrast(T.onFill, T.accentBrandPressed, style), 3, "label on the pressed fill \(style.rawValue)")
        }
    }

    /// The detail's containers are the neutral card grey (white in light) over
    /// the same ground as the dashboard: no hue in either mode.
    func testDetailContainersAreNeutralOverTheSameGround() {
        typealias T = Theme.UIColors
        assertToken(T.detailContainer, light: 0xffffff, dark: 0x1c1c1e, "surface/detail-container")
        assertToken(T.appBackground, light: 0xf2f2f7, dark: 0x000000, "the ground stays the dashboard's")
        for style in [UIUserInterfaceStyle.light, .dark] {
            let fill = resolve(T.detailContainer, style)
            assertDoesNotLeanGreen(fill, "detail container \(style.rawValue)")
            XCTAssertGreaterThanOrEqual(contrast(T.primaryText, T.detailContainer, style), 4.5, "primary \(style.rawValue)")
        }
        XCTAssertGreaterThanOrEqual(contrast(T.accentBrand, T.detailContainer, .dark), 4.5, "accent dark")
        XCTAssertGreaterThanOrEqual(contrast(T.accentBrand, T.detailContainer, .light), 3, "accent glyph light")
        // Dark keeps its lift off the ground.
        XCTAssertGreaterThan(luminance(resolve(T.detailContainer, .dark)), luminance(resolve(T.appBackground, .dark)))
        XCTAssertGreaterThanOrEqual(contrast(T.secondaryText, T.detailContainer, .dark), 4.5, "secondary on the dark container")
    }

    /// The surface the Activity page's containers draw on: white in light,
    /// the neutral card grey in dark (approved token table). Pinned to the
    /// literal values, because the card and the container tokens now hold
    /// the same values, so a comparison between the two tokens could never fail.
    func testDetailSurfaceIsWhiteInLightAndTheNeutralCardGreyInDark() {
        assertToken(Theme.UIColors.detailSurface, light: 0xffffff, dark: 0x1c1c1e, "detail surface")
    }

    /// The highlighted "Your hours" row takes a full-strength iOS blue 1pt
    /// outline in BOTH appearances and no wash (owner, 2026-12-18: "outline
    /// with the iOS blue color", then "Light gets the blue outline too").
    func testYourHoursRowIsAFullBlueOutlineInBothAppearancesWithNoWash() {
        typealias T = Theme.UIColors
        assertToken(T.detailHighlightOutline, light: 0x007aff, dark: 0x0a84ff, lightAlpha: 100, darkAlpha: 100, "detail highlight outline")
        XCTAssertEqual(Theme.detailHighlightOutlineWidth, 1)
    }

    /// Selection strokes: 1pt in dark (every approved dark creation frame),
    /// light keeps 1.5 for a ring and 2 for the Priority outline.
    func testSelectionStrokesAreOnePointInDarkAndKeepTheirLightWidths() {
        XCTAssertEqual(Theme.SelectionStroke.ringWidth(for: .dark), 1)
        XCTAssertEqual(Theme.SelectionStroke.outlineWidth(for: .dark), 1)
        XCTAssertEqual(Theme.SelectionStroke.ringWidth(for: .light), 1.5)
        XCTAssertEqual(Theme.SelectionStroke.outlineWidth(for: .light), 2)
    }

    // MARK: No tint green left (owner, 2026-12-14: "I do not want this app to have a tint green theme")

    /// Every surface, text, accent and control token is neutral or blue in
    /// both modes. A green-leaning value (green channel above both red and
    /// blue) fails. The rating and chip-rating colours are the weather's
    /// voice and are not in this list.
    func testNoNonRatingTokenLeansGreen() {
        typealias T = Theme.UIColors
        let tokens: [(String, UIColor)] = [
            ("appBackground", T.appBackground), ("cardBackground", T.cardBackground),
            ("detailContainer", T.detailContainer), ("detailSurface", T.detailSurface),
            ("primaryText", T.primaryText),
            ("secondaryText", T.secondaryText), ("onFill", T.onFill),
            ("accentBrand", T.accentBrand), ("accentBrandFill", T.accentBrandFill),
            ("accentBrandPressed", T.accentBrandPressed), ("disabledFill", T.disabledFill),
            ("disabledLabel", T.disabledLabel), ("accentTint", T.accentTint),
            ("timelineTrack", T.timelineTrack), ("divider", T.divider),
            ("chipNeutralText", T.chipText(.neutral)), ("chipNeutralBackground", T.chipBackground(.neutral)),
            ("editorProgressTrack", T.editorProgressTrack),
            ("wizardFill", T.wizardFill), ("wizardFillPressed", T.wizardFillPressed),
            ("wizardSelectedStroke", T.wizardSelectedStroke), ("wizardSelectedGlyph", T.wizardSelectedGlyph),
            ("wizardSelectedTint", T.wizardSelectedTint),
            ("raisedControlFill", T.raisedControlFill),
        ]
        for (name, token) in tokens {
            for style in [UIUserInterfaceStyle.light, .dark] {
                assertDoesNotLeanGreen(resolve(token, style), "\(name) \(style.rawValue)")
            }
        }
    }

    // MARK: Depth light (dark only)

    /// The weak background light every dark screen but the Activity page
    /// takes: white over the pure black ground, 8% at the centre, 4.5% half
    /// way out, clear at the edge. Light mode draws nothing.
    func testBackgroundLightTokens() {
        typealias T = Theme.UIColors
        assertToken(T.backgroundLightPeak, light: 0xffffff, dark: 0xffffff, lightAlpha: 0, darkAlpha: 8, "background light peak")
        assertToken(T.depthLightClear, light: 0xffffff, dark: 0xffffff, lightAlpha: 0, darkAlpha: 0, "depth light edge")
    }

    /// The Activity page's own, stronger light, read from the approved frame
    /// (white 13 / 12 / 7 / 2.7 / 0 percent at 0 / 0.40 / 0.65 / 0.85 / 1).
    func testActivityBackgroundLightTokens() {
        typealias T = Theme.UIColors
        assertToken(T.activityLightPeak, light: 0xffffff, dark: 0xffffff, lightAlpha: 0, darkAlpha: 13, "activity light peak")
        assertToken(T.activityLightInner, light: 0xffffff, dark: 0xffffff, lightAlpha: 0, darkAlpha: 12, "activity light inner")
        assertToken(T.activityLightMiddle, light: 0xffffff, dark: 0xffffff, lightAlpha: 0, darkAlpha: 7, "activity light middle")
    }

    private func assertStop(_ stop: BackgroundLightStop, location: Double, darkAlpha: Double,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(stop.location, location, accuracy: 0.0001, "stop location", file: file, line: line)
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        let dark = stop.color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        XCTAssertTrue(dark.getRed(&red, green: &green, blue: &blue, alpha: &alpha), file: file, line: line)
        XCTAssertEqual(Double(alpha), darkAlpha, accuracy: 0.0005, "stop alpha in dark", file: file, line: line)
        let light = stop.color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        XCTAssertTrue(light.getRed(&red, green: &green, blue: &blue, alpha: &alpha), file: file, line: line)
        XCTAssertEqual(Double(alpha), 0, accuracy: 0.0001, "stop alpha in light: depth is dark only", file: file, line: line)
    }

    func testTheWeakBackgroundLightShape() {
        let style = BackgroundLightStyle.weak
        XCTAssertEqual(style.centreY, 380, "centre 380 pt from the top")
        XCTAssertEqual(style.horizontalRadius, 420)
        XCTAssertEqual(style.verticalRadius, 560)
        XCTAssertEqual(style.stops.count, 3)
        guard style.stops.count == 3 else { return }
        assertStop(style.stops[0], location: 0, darkAlpha: 0.08)
        assertStop(style.stops[1], location: 0.5, darkAlpha: 0.045)
        assertStop(style.stops[2], location: 1, darkAlpha: 0)
    }

    /// Read from node 1009:2187 (Activity page, Explore) of the approved page:
    /// centre x 50%, y 380; radii 480 by 620; the five stops below.
    func testTheActivityBackgroundLightShape() {
        let style = BackgroundLightStyle.activity
        XCTAssertEqual(style.centreY, 380)
        XCTAssertEqual(style.horizontalRadius, 480)
        XCTAssertEqual(style.verticalRadius, 620)
        XCTAssertEqual(style.stops.count, 5)
        guard style.stops.count == 5 else { return }
        assertStop(style.stops[0], location: 0, darkAlpha: 0.13)
        assertStop(style.stops[1], location: 0.40, darkAlpha: 0.12)
        assertStop(style.stops[2], location: 0.65, darkAlpha: 0.07)
        assertStop(style.stops[3], location: 0.85, darkAlpha: 0.027)
        assertStop(style.stops[4], location: 1, darkAlpha: 0)
    }

    /// Sheen: white 5% at the card's top fading to nothing 60% down. Edge: a
    /// 1pt inside stroke, white 16% at the top, 6% in the middle, 4% at the
    /// bottom. The edge replaces the old 1pt top highlight.
    func testCardSheenAndEdgeTokens() {
        typealias T = Theme.UIColors
        assertToken(T.cardSheenTop, light: 0xffffff, dark: 0xffffff, lightAlpha: 0, darkAlpha: 5, "card sheen")
        assertToken(T.cardEdgeTop, light: 0xffffff, dark: 0xffffff, lightAlpha: 0, darkAlpha: 16, "card edge top")
        assertToken(T.cardEdgeMiddle, light: 0xffffff, dark: 0xffffff, lightAlpha: 0, darkAlpha: 6, "card edge middle")
        assertToken(T.cardEdgeBottom, light: 0xffffff, dark: 0xffffff, lightAlpha: 0, darkAlpha: 4, "card edge bottom")
        XCTAssertEqual(Theme.cardSheenEndLocation, 0.6, accuracy: 0.0001)
        XCTAssertEqual(Theme.cardEdgeWidth, 1)
    }

    /// The card's inner shadow: white 6%, one point down, no blur. It is the
    /// faint light line just inside a dark card's top edge.
    func testCardInnerShadowToken() {
        typealias T = Theme.UIColors
        assertToken(T.cardInnerShadow, light: 0xffffff, dark: 0xffffff, lightAlpha: 0, darkAlpha: 6, "card inner shadow")
        XCTAssertEqual(Theme.cardInnerShadowOffsetY, 1)
    }

    /// Round glass buttons in dark: fill #2C2C2E and a white 22% stroke.
    func testRaisedControlTokens() {
        typealias T = Theme.UIColors
        assertToken(T.raisedControlFill, light: 0x2c2c2e, dark: 0x2c2c2e, lightAlpha: 0, darkAlpha: 100, "raised control fill")
        assertToken(T.raisedControlStroke, light: 0xffffff, dark: 0xffffff, lightAlpha: 0, darkAlpha: 22, "raised control stroke")
        XCTAssertEqual(Theme.raisedControlStrokeWidth, 1, "raised control stroke width")
    }

    /// Depth is dark only: every depth token is fully clear in light.
    func testDepthTokensAreClearInLight() {
        typealias T = Theme.UIColors
        let depthTokens: [(String, UIColor)] = [
            ("backgroundLightPeak", T.backgroundLightPeak), ("backgroundLightMid", T.backgroundLightMid),
            ("depthLightClear", T.depthLightClear),
            ("activityLightPeak", T.activityLightPeak), ("activityLightInner", T.activityLightInner),
            ("activityLightMiddle", T.activityLightMiddle), ("activityLightOuter", T.activityLightOuter),
            ("cardSheenTop", T.cardSheenTop), ("cardEdgeTop", T.cardEdgeTop),
            ("cardEdgeMiddle", T.cardEdgeMiddle), ("cardEdgeBottom", T.cardEdgeBottom),
            ("cardInnerShadow", T.cardInnerShadow),
            ("raisedControlFill", T.raisedControlFill), ("raisedControlStroke", T.raisedControlStroke),
        ]
        for (name, token) in depthTokens {
            XCTAssertEqual(resolve(token, .light).alpha, 0, "\(name) must be clear in light")
        }
    }

    // MARK: Activity creation: the quieter dark blue (owner, 2026-12-14: "turn it down a down")

    /// Read from the five dark creation frames (1009:2344, 2387, 2445, 2477,
    /// 2508): fills #086CD1, selection stroke #0A84FF at 60%, the glyph of a
    /// selected tile neutral #F2F2F7. Light keeps the table's iOS blue.
    func testWizardTokensUseTheQuieterBlueInDark() {
        typealias T = Theme.UIColors
        assertToken(T.wizardFill, light: 0x007aff, dark: 0x086cd1, "wizard fill (buttons, progress, tick, chosen tile)")
        assertToken(T.wizardFillPressed, light: 0x007aff, dark: 0x086cd1, lightAlpha: 85, darkAlpha: 85, "wizard pressed fill")
        assertToken(T.wizardSelectedStroke, light: 0x007aff, dark: 0x0a84ff, lightAlpha: 100, darkAlpha: 60, "wizard selection stroke")
        assertToken(T.wizardSelectedGlyph, light: 0x007aff, dark: 0xf2f2f7, "wizard selected glyph")
        assertToken(T.wizardSelectedTint, light: 0x007aff, dark: 0x086cd1, lightAlpha: 18, darkAlpha: 16, "wizard selected icon tile fill")
    }

    /// The wizard's progress track: gray/100 in light (the ground is gray/50,
    /// so the shared track would vanish there), the neutral track in dark.
    func testEditorProgressTrackReadsFromTheTheme() {
        assertToken(Theme.UIColors.editorProgressTrack, light: 0xe5e5ea, dark: 0x3a3a3c, "editor progress track")
        var dark = EnvironmentValues()
        dark.colorScheme = .dark
        assertSame(EditorProgressBar.track.resolve(in: dark), Color(hex: 0x3a3a3c).resolve(in: dark), "bar track dark")
    }

    /// The dark card overlay glass (hours-over overlay) is the approved
    /// #1C1C1E at 62% (token table, "RethinkLayout glass fill"). Compared with
    /// the literal value, not with the card token it reads from.
    func testPassedCardOverlayDarkFillIsTheCardGreyAt62Percent() {
        var dark = EnvironmentValues()
        dark.colorScheme = .dark
        assertSame(RethinkLayout.Overlay.darkFill.resolve(in: dark),
                   Color(hex: 0x1c1c1e, opacity: 0.62).resolve(in: dark), "overlay dark fill")
    }

    // MARK: Asset catalogue colours

    /// The two asset colours Part A changed, read from the app's asset
    /// catalogue in both appearances: `AccentColor` (switches and the global
    /// tint) is the iOS blue, and `LaunchBackground` is pure black in dark and
    /// keeps its cream in light.
    func testAccentColorAndLaunchBackgroundAssets() throws {
        let appBundle = Bundle(for: DashboardViewModel.self)
        let accentColor = try XCTUnwrap(UIColor(named: "AccentColor", in: appBundle, compatibleWith: nil),
                                        "AccentColor is in the asset catalogue")
        let launchBackground = try XCTUnwrap(UIColor(named: "LaunchBackground", in: appBundle, compatibleWith: nil),
                                             "LaunchBackground is in the asset catalogue")
        assertToken(accentColor, light: 0x007aff, dark: 0x0a84ff, "asset AccentColor")
        assertToken(launchBackground, light: 0xffefd4, dark: 0x000000, "asset LaunchBackground")
    }

    // MARK: Raw tints moved into the theme (values unchanged)

    /// These were raw values in views; they now read from `Theme`. A move, not
    /// a change, so these pins pass the moment the tokens exist (no red step).
    func testMovedRawTintsKeepTheirValues() {
        var dark = EnvironmentValues()
        dark.colorScheme = .dark
        assertSame(Theme.glassOverlayLightFill.resolve(in: dark), Color.white.opacity(0.62).resolve(in: dark), "light glass fill")
        assertSame(Theme.glassOverlayGreyWash.resolve(in: dark),
                   Color(hex: 0x8e8e93, opacity: 0.2).resolve(in: dark), "grey wash")
        assertSame(Theme.glassOverlayLightRim.resolve(in: dark), Color.white.resolve(in: dark), "light rim")
        assertSame(Theme.progressFillSheen.resolve(in: dark), Color.white.opacity(0.3).resolve(in: dark), "progress sheen")
        assertSame(Theme.segmentThumbShadow.resolve(in: dark), Color.black.opacity(0.12).resolve(in: dark), "thumb shadow")
        // The overlay's dark rim is the raised-control stroke: one token.
        assertSame(RethinkLayout.Overlay.darkRim.resolve(in: dark), Theme.raisedControlStroke.resolve(in: dark), "dark rim")
        assertSame(RethinkLayout.Overlay.darkRim.resolve(in: dark), Color.white.opacity(0.22).resolve(in: dark), "dark rim value")
    }
}
