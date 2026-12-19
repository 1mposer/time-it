import SwiftUI

/// Every number of the lane-RETHINK surfaces (Figma Mess around, row "Edit
/// round 1 — Final - Opus v2", owner-approved 2026-11-16) in one place, so
/// the owner can move things by eye. Owner rule 2026-11-16: every padding,
/// gap and radius sits on Apple's base-4 grid (`Grid`), preferring the
/// 8-multiples; radii nest as outer = inner + padding, and every rounded
/// container is a superellipse (`RoundedRectangle(style: .continuous)`).
enum RethinkLayout {
    /// The base-4 grid. Move a value by picking another step.
    enum Grid {
        static let x1: CGFloat = 4
        static let x2: CGFloat = 8
        static let x3: CGFloat = 12
        static let x4: CGFloat = 16
        static let x5: CGFloat = 20
        static let x6: CGFloat = 24
        static let x8: CGFloat = 32
        static let x10: CGFloat = 40
        static let x12: CGFloat = 48
    }

    // MARK: The one padding (owner, 2026-11-15)

    /// Inside every container.
    static let inset = Grid.x4
    /// Between containers.
    static let gap = Grid.x4
    /// The page's side margin.
    static let margin = Grid.x4
    /// Rows, the highlight band, the back pill.
    static let innerRadius = Grid.x2
    /// Cards, hero, metric cards, hours-over row, Coming days, overlay:
    /// inner + padding.
    static let outerRadius = innerRadius + inset

    /// The superellipse every rounded container uses.
    static func shape(_ radius: CGFloat = outerRadius) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    // MARK: Dashboard card (frame 1 `921:19890`)

    enum Card {
        /// The ring column: 64 wide, the 48pt ring centred in it.
        static let ringColumnWidth = Grid.x4 * 4
        static let ringDiameter = Grid.x12
        /// Ring → caption (Figma 9 → snapped to 8).
        static let ringToCaption = Grid.x2
        /// Ring column → text column.
        static let columnGap = Grid.x4
        /// Name row → hour bars.
        static let nameToStrip = Grid.x2
        static let stripHeight: CGFloat = 6
        static let stripSegmentGap: CGFloat = 2
        /// Bars → hour numbers.
        static let stripToNumerals = Grid.x1
        /// Hour numbers → verdict line ("with padding").
        static let numeralsToVerdict = Grid.x2
        /// Verdict line → full-width week dots.
        static let verdictToDots = Grid.x2
        static let nameFont: CGFloat = 17
        static let verdictFont: CGFloat = 12
        static let numeralFont: CGFloat = 11
        static let captionFont: CGFloat = 13
        static let iconSize: CGFloat = 18
        static let iconToName = Grid.x2
    }

    // MARK: Card overlay (frame 5 `921:20600`)

    enum Overlay {
        /// Figma backdrop blur 20 (v2) — CSS / SwiftUI radius 10.
        static let blur: CGFloat = 10
        static let copyFont: CGFloat = 15
        static let copyLineSpacing: CGFloat = 4
        static let hintFont: CGFloat = 13
        static let copyToHint = Grid.x2
        static let rimWidth: CGFloat = 1
        /// The copy's Dynamic Type ceiling and shrink floor — the overlay
        /// can never be taller than the card it covers.
        static let typeCap: DynamicTypeSize = .accessibility1
        static let minimumScale: CGFloat = 0.5
        /// The overlay's glass tints, all read from `Theme`: the dark glass is
        /// the card colour at 62%, and the dark rim is the raised-control
        /// stroke (the same white 22%), so one token serves both.
        static let lightFill = Theme.glassOverlayLightFill
        static let darkFill = Theme.cardBackground.opacity(0.62)
        static let greyWash = Theme.glassOverlayGreyWash
        static let lightRim = Theme.glassOverlayLightRim
        static let darkRim = Theme.raisedControlStroke
    }

    // MARK: Detail hero (frames 2 / 4 / 6)

    enum Hero {
        static let ringDiameter = Grid.x4 * 4
        static let ringToCaption = Grid.x1
        static let columnGap = Grid.x4
        static let verdictFont: CGFloat = 17
        static let stripHeight: CGFloat = 5
        static let stripToNumerals = Grid.x1
        static let headerToStrip = Grid.x2
        static let numeralsToCaption = Grid.x1
        static let captionFont: CGFloat = 13
        // Explore
        static let stepDiameter = Grid.x8
        static let pillHeight = Grid.x6
        static let pillRadius = innerRadius
        static let switchToPills = Grid.x2
        static let pillsToBestBar = Grid.x2
        static let bestBarHeight: CGFloat = 3
        static let headerToRows = Grid.x2
        static let rowFont: CGFloat = 13
        /// Text 16 + 2 × 8 band inset: the rows sit at an even 32 pitch.
        static let rowHeight = Grid.x8
        static let bandHorizontalInset = Grid.x3
        static let valueColumn: CGFloat = 96
        static let rowsToBack = Grid.x2
        static let backHeight: CGFloat = 36
        static let backGlyphToText = Grid.x2
    }

    // MARK: Report / Explore switch (owner rule: r12 thumb in r16, 4 inset)

    enum Switch {
        static let inset = Grid.x1
        static let thumbWidth: CGFloat = 36
        static let thumbHeight = Grid.x6
        static let thumbRadius = Grid.x3
        static let radius = thumbRadius + inset
        static var width: CGFloat { thumbWidth * 2 + inset * 2 }
        static var height: CGFloat { thumbHeight + inset * 2 }
        static let glyphSize: CGFloat = 14
    }

    // MARK: Hours-over row (frames 3 / 3b)

    enum HoursOver {
        static let glyphSize: CGFloat = 28
        static let glyphToText = Grid.x3
        static let titleFont: CGFloat = 15
        static let subtitleFont: CGFloat = 13
        static let titleToSubtitle = Grid.x1
        static let pressedBorder: CGFloat = 2
        static let pressDuration: Double = 0.2
        static let slideDuration: Double = 0.3
    }

    // MARK: Coming days (frame 7 `921:21142`)

    enum ComingDays {
        static let titleFont: CGFloat = 11
        static let titleToRows = Grid.x2
        static let rowHeight = Grid.x8
        static let dotSize = Grid.x2
        static let dotToName = Grid.x2
        static let nameFont: CGFloat = 14
        static let nameColumn = Grid.x12
        static let lineFont: CGFloat = 11
        static let averageFont: CGFloat = 11
    }
}

/// The hairline between two rows of a card, starting `leadingInset` from the
/// card's left edge (under the row's words, not under its icon).
struct RethinkRowDivider: View {
    let leadingInset: CGFloat

    var body: some View {
        Rectangle()
            .fill(Theme.divider)
            .frame(height: Theme.cardHairlineWidth)
            .padding(.leading, leadingInset)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Inside a card row: the 16-point side inset, a vertical padding and a
    /// least height (12 and 52 unless a row says otherwise).
    func rethinkRowPadding(verticalPadding: CGFloat = RethinkLayout.Grid.x3,
                           minHeight: CGFloat = 52) -> some View {
        padding(.horizontal, RethinkLayout.inset)
            .padding(.vertical, verticalPadding)
            .frame(minHeight: minHeight)
    }

    /// A card: the app's card colour in the 24-point superellipse, clipping
    /// its content, with the shared light and edge (`cardLift`), its rows
    /// kept inside the edge as the frames draw them (`RethinkPage.cardEdgeInset`).
    /// The one card of Settings, the Location screen and Set Location.
    func rethinkCard() -> some View {
        modifier(RethinkCard())
    }
}

/// The page frame shared by Settings, the Location screen and the city
/// search: the space above the first element, and how far a card keeps its
/// rows inside its edge.
enum RethinkPage {
    /// The first element's usual gap under the bar's round controls
    /// (Settings' first card, in the frames).
    static let usualGapBelowBarControls: CGFloat = RethinkLayout.Grid.x4

    /// From iOS 26 the sheet's navigation bar reaches this far below its
    /// round controls (measured on the iOS 26.5 simulator: 10.2), and the
    /// page's content starts under the bar, not under the controls. Below
    /// iOS 26 the bar ends with its controls.
    static let barDepthBelowControlsFromIOS26: CGFloat = 10

    /// The page's own space above its first element, so the element sits
    /// `gapBelowBarControls` under the bar's controls (a frame value:
    /// Settings 16, the Location screen 20, the city search 10).
    static func topPadding(gapBelowBarControls: CGFloat, barReachesBelowItsControls: Bool) -> CGFloat {
        guard barReachesBelowItsControls else { return gapBelowBarControls }
        return max(0, gapBelowBarControls - barDepthBelowControlsFromIOS26)
    }

    /// The frames keep a card's rows inside its edge stroke, so the card is
    /// that much taller above its first row and below its last: the 1-point
    /// edge in dark, the 0.5-point hairline in light (`cardLift`).
    static func cardEdgeInset(isDarkAppearance: Bool) -> CGFloat {
        isDarkAppearance ? Theme.cardEdgeWidth : Theme.cardHairlineWidth
    }
}

/// A scrolling page on the app's ground (with the weak background light),
/// its first element `gapBelowBarControls` under the bar's round controls as
/// the frames draw it. One frame for Settings, the Location screen and the
/// city search.
struct RethinkScrollPage<Content: View>: View {
    private let gapBelowBarControls: CGFloat
    private let spacing: CGFloat
    private let content: Content

    init(gapBelowBarControls: CGFloat = RethinkPage.usualGapBelowBarControls,
         spacing: CGFloat = RethinkLayout.gap,
         @ViewBuilder content: () -> Content) {
        self.gapBelowBarControls = gapBelowBarControls
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) {
                content
            }
            .padding(.horizontal, RethinkLayout.margin)
            .padding(.top, topPadding)
            .padding(.bottom, RethinkLayout.margin)
        }
        .appGround()
    }

    /// From iOS 26 the bar reaches below its controls, so less of the page's
    /// own space is needed (see `RethinkPage`).
    private var topPadding: CGFloat {
        if #available(iOS 26, *) {
            return RethinkPage.topPadding(gapBelowBarControls: gapBelowBarControls,
                                          barReachesBelowItsControls: true)
        }
        return RethinkPage.topPadding(gapBelowBarControls: gapBelowBarControls,
                                      barReachesBelowItsControls: false)
    }
}

private struct RethinkCard: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .padding(.vertical, RethinkPage.cardEdgeInset(isDarkAppearance: colorScheme == .dark))
            .background(Theme.cardBackground, in: RethinkLayout.shape())
            .clipShape(RethinkLayout.shape())
            .cardLift(cornerRadius: RethinkLayout.outerRadius)
    }
}
