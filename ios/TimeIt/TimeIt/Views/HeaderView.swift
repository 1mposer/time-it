import SwiftUI
import UIKit

/// Gradient dashboard header: Active location name, the current-hour
/// temperature as the big numeral, and a meta line of wall-clock time +
/// wind + humidity (from `hours[0]`; FIGMA.md §12 ruling 7). The numeral
/// falls back to `—°` while loading or on error, and a missing wind or
/// humidity drops its segment; in the no-location state the numeral and the
/// weather segments hide entirely (`showsWeather`) — no fabricated
/// conditions — and the meta line keeps only the clock. Top-right control is the
/// Settings gear — no sign-in (ADR-0001); top-left, mirroring it, the
/// light/dark toggle (owner ruling 2026-11-11).
struct HeaderView: View {
    /// Active location's display name (picked city, "Current location", or
    /// the cached name); nil renders "NO LOCATION".
    let locationName: String?
    /// Current forecast hour (`forecast.hours.first`); nil while loading or
    /// on error — placeholders show.
    let currentHour: HourlyWeather?
    /// False in the no-location state — hides temp/conditions rather than
    /// show placeholders for a nonexistent location.
    var showsWeather = true
    /// The forecast location's IANA zone — the clock ticks in it, so a
    /// Bangkok home shows Bangkok time from anywhere. nil (no forecast yet)
    /// falls back to the device clock.
    var timezoneIdentifier: String? = nil
    /// Wind-speed display unit (#26); the hour's value is km/h.
    var windUnit: WindSpeedUnit = .kmh
    /// The appearance on screen — the toggle switches to its opposite.
    var appearance: AppAppearance = .light
    /// The light/dark toggle's action; nil hides the toggle.
    var onAppearanceTap: (() -> Void)? = nil
    /// Opens the Location screen. nil (the default) keeps the older tap:
    /// show a cut name in full, fold it back on the next tap, nothing more.
    /// Given: a name that fits opens it on the first tap, a cut name on the
    /// second (`LocationNameReveal.tapped`).
    var onLocationNameTap: (() -> Void)? = nil
    let onGearTap: () -> Void

    /// The toggle glyph's accumulated turn — 180° per tap, so it always
    /// spins the same way.
    @State private var toggleTurn: Double = 0
    /// The top line's tap-to-show-in-full state.
    @StateObject private var nameReveal = LocationNameReveal()
    /// The name's height held to the line limit, and free of it — measured
    /// from hidden copies (see `locationLine`).
    @State private var limitedNameHeight: CGFloat = 0
    @State private var freeNameHeight: CGFloat = 0
    /// The full width the top line is offered, read from an empty
    /// zero-height row just above it (see `body`).
    @State private var offeredNameLineWidth: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The name, the arrow and the gap between them scale with Dynamic Type
    /// like the old `scaledFont(size: 11)` did (caption2 is the text style
    /// `Theme.Typography` maps 11 and 9 to).
    @ScaledMetric(relativeTo: .caption2) private var nameSize: CGFloat = 11
    @ScaledMetric(relativeTo: .caption2) private var arrowSize: CGFloat = HeaderCopy.locationArrowSize
    @ScaledMetric(relativeTo: .caption2) private var arrowGap: CGFloat = HeaderCopy.locationArrowGapFromLastLetter
    @ScaledMetric(relativeTo: .caption2) private var arrowInkSideSpace: CGFloat = HeaderCopy.locationArrowInkSideSpace

    /// The Settings gear's glass circle — the HIG 44pt target.
    static let gearDiameter: CGFloat = 44
    /// A round button's reach in from the content edge (13 from the screen
    /// edge + 44 wide − the content's 20 inset). The gear (right) and the
    /// appearance toggle (left) are the same size and distance.
    private static let circleReach: CGFloat = gearDiameter + 13 - 20
    /// The location label's inset on both sides: clear of both circles by
    /// the same 16pt the meta line leaves between its groups, so the text
    /// (and its "…") never touches a button and stays centred.
    static let locationSideInset: CGFloat = circleReach + Theme.Spacing.xl

    /// The top line stops at this many lines, tail ellipsis after.
    static let locationNameLineLimit = 2
    /// The name's letter spacing.
    private static let locationNameTracking: CGFloat = 1.4

    /// The meta line's three readings (clock, wind, humidity) — grown from
    /// 13 → 17 → 22 to fill the dead space above the first card (owner, build 10
    /// POLISH item 1); scales as body text (Dynamic Type, owner ruling 8).
    static let metaFontSize: CGFloat = 22
    /// The meta glyphs grow with the readings (11 at the old 13pt).
    static let metaGlyphSize: CGFloat = 18

    /// The meta line's glyphs scale with its text (Dynamic Type, owner
    /// ruling 8); the big numeral and the gear stay fixed.
    @ScaledMetric(relativeTo: .body) private var metaGlyph: CGFloat = HeaderView.metaGlyphSize

    /// The clock text at `date` in the given zone (device zone when nil or
    /// unresolvable) — pinned by HeaderClockTests.
    static func clockText(for date: Date, timezoneIdentifier: String?) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        if let timezoneIdentifier, let zone = TimeZone(identifier: timezoneIdentifier) {
            style.timeZone = zone
        }
        return date.formatted(style)
    }

    /// The meta line at `date`: the clock alone in the no-location state,
    /// else clock + whatever weather the hour carries.
    private func metaSegments(at date: Date) -> [HeaderCopy.MetaSegment] {
        let clock = Self.clockText(for: date, timezoneIdentifier: timezoneIdentifier)
        guard showsWeather else { return [.clock(clock)] }
        return HeaderCopy.metaSegments(clock: clock,
                                       windKmh: currentHour?.windSpeed,
                                       humidity: currentHour?.humidity,
                                       windUnit: windUnit)
    }

    /// The top line: the location's name, cut after two lines with a tail
    /// ellipsis. A tap on a cut name shows it in full for 5 seconds (or until
    /// the next tap); a name that fits opens the Location screen on the
    /// first tap when the header has that action (and ignores taps when it
    /// has none). Whether it is cut is measured: two hidden copies of the
    /// name, one held to the limit and one free, differ in height exactly
    /// when the limit hides something. The copies are laid out at the width
    /// the line is offered (`offeredNameLineWidth`), not at the width the
    /// shown text ends up with, which is only as wide as its longest line.
    private var locationLine: some View {
        let shownName = (locationName ?? "No location").uppercased()
        // The arrow is part of the name's text. The two hidden measuring
        // copies carry it whenever the header can open Location, so "cut"
        // is judged on the name as it is drawn in full; the shown copy
        // carries it only when a tap now opens Location.
        let hasOpenAction = onLocationNameTap != nil
        let showsArrow = LocationNameReveal.showsOpensArrow(hasOpenAction: hasOpenAction,
                                                           nameIsCut: nameIsCut,
                                                           isShowingFullName: nameReveal.isShowingFullName)
        return locationText(shownName,
                            showsArrow: showsArrow,
                            lineLimit: nameReveal.isShowingFullName ? nil : Self.locationNameLineLimit)
            .background {
                ZStack {
                    locationText(shownName, showsArrow: hasOpenAction, lineLimit: Self.locationNameLineLimit)
                        .frame(width: measuringWidth)
                        .readHeight { limitedHeight in
                            limitedNameHeight = limitedHeight
                        }
                    locationText(shownName, showsArrow: hasOpenAction, lineLimit: nil)
                        .frame(width: measuringWidth)
                        .readHeight { freeHeight in
                            freeNameHeight = freeHeight
                        }
                }
                .hidden()
                .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                nameReveal.tapped(nameIsCut: nameIsCut, onOpenLocation: onLocationNameTap)
            }
            .onChange(of: shownName) { _, _ in nameReveal.hide() }
            // One accessibility element for the shown text and its hidden
            // measuring copies. Without this boundary the identifier and the
            // button trait below also reached the measuring copies, and UI
            // tests found a second, empty, zero-size "headerLocation" button.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(shownName)
            .accessibilityIdentifier("headerLocation")
            .modifier(OpensLocationTrait(onOpenLocation: onLocationNameTap))
    }

    /// The width the measuring copies get: the full width the line is
    /// offered, or nil (the shown text's own width) until it is measured.
    private var measuringWidth: CGFloat? {
        offeredNameLineWidth > 0 ? offeredNameLineWidth : nil
    }

    /// True when the line limit is hiding part of the name right now.
    private var nameIsCut: Bool { freeNameHeight > limitedNameHeight + 0.5 }

    /// The name, then (when `showsArrow`) a no-break space and the arrow, as
    /// one text run: the arrow wraps with the text and can never start a line
    /// of its own, because a no-break space is the only thing between the
    /// last letter and the arrow.
    private func locationNameRun(_ shownName: String, showsArrow: Bool) -> Text {
        let nameFont = Font.system(size: nameSize, weight: .medium)
        let name = Text(shownName).font(nameFont).tracking(Self.locationNameTracking)
        guard showsArrow else { return name }
        let noBreakSpace = "\u{00A0}"
        let spaceAdvance = (noBreakSpace as NSString)
            .size(withAttributes: [.font: UIFont.systemFont(ofSize: nameSize, weight: .medium)]).width
        let gapTracking = HeaderCopy.locationArrowGapTracking(gap: arrowGap,
                                                              nameTracking: Self.locationNameTracking,
                                                              spaceAdvance: spaceAdvance,
                                                              inkSideSpace: arrowInkSideSpace)
        let gap = Text(noBreakSpace).font(nameFont).tracking(gapTracking)
        let arrow = Text(Image(systemName: HeaderCopy.locationArrowSymbol))
            .font(.system(size: arrowSize, weight: .semibold))
        return name + gap + arrow
    }

    private func locationText(_ shownName: String, showsArrow: Bool, lineLimit: Int?) -> some View {
        locationNameRun(shownName, showsArrow: showsArrow)
            .foregroundStyle(Theme.onGradient.opacity(0.85))
            .multilineTextAlignment(.center)
            .lineLimit(lineLimit)
            .truncationMode(.tail)
            .fixedSize(horizontal: false, vertical: true)
            // A long or scaled name wraps clear of both circles. The hidden
            // measuring copies use this same text view, so they get the same
            // width and the "is it cut" check matches what is drawn.
            .padding(.horizontal, Self.locationSideInset)
    }

    @ViewBuilder
    private func metaItem(_ segment: HeaderCopy.MetaSegment) -> some View {
        switch segment {
        case .clock(let text):
            Text(text)
                .accessibilityIdentifier("headerTime")
        case .wind(let text):
            HStack(spacing: 4) {
                ActivityIconView(identifier: "wind", size: metaGlyph)
                    .opacity(0.85)
                    .accessibilityLabel("Wind")
                Text(text)
            }
        case .humidity(let text):
            HStack(spacing: 4) {
                ActivityIconView(identifier: "humidity.fill", size: metaGlyph)
                    .opacity(0.85)
                    .accessibilityLabel("Humidity")
                Text(text)
            }
        }
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 0) {
                // Empty and zero tall, so nothing moves; it only reports the
                // width the name line is offered, for the measuring copies.
                Color.clear
                    .frame(height: 0)
                    .readWidth { offeredWidth in
                        offeredNameLineWidth = offeredWidth
                    }
                    .accessibilityHidden(true)

                locationLine

                if showsWeather {
                    // The temperature numeral (rulings 7 / 6b / 8a): light,
                    // with a firmer shadow and a local scrim — a soft dark
                    // pool centred on it — so it reads over the lighter melt.
                    Text(HeaderCopy.numeral(temp: currentHour?.temp))
                        .font(.system(size: 60, weight: .light))
                        .tracking(-2.5)
                        .foregroundStyle(Theme.onGradient)
                        .numeralLegibility()
                        .background {
                            Ellipse()
                                .fill(Theme.shadowInk.opacity(Theme.Fade.scrimOpacity))
                                .frame(width: Theme.Fade.scrimSize.width,
                                       height: Theme.Fade.scrimSize.height)
                                .blur(radius: Theme.Fade.scrimBlur)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                        .accessibilityIdentifier("headerTemp")
                        .padding(.top, Theme.Spacing.headerLocationToNumeral)
                }

                // The meta line — clock, wind, humidity (Figma Meta row:
                // 16pt between groups, 4pt icon → value, no separator
                // glyph; 17pt regular since build 10, POLISH item 1). The clock is not weather, so it stays in
                // the no-location state; it ticks in the forecast zone.
                // One line while it fits; at large text sizes the segments
                // stack rather than run off the screen.
                TimelineView(.everyMinute) { context in
                    let segments = metaSegments(at: context.date)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 16) {
                            ForEach(segments, id: \.self) { segment in
                                metaItem(segment)
                            }
                        }
                        VStack(spacing: 4) {
                            ForEach(segments, id: \.self) { segment in
                                metaItem(segment)
                            }
                        }
                    }
                }
                .scaledFont(size: Self.metaFontSize)
                .tracking(0.1)
                .foregroundStyle(Theme.onGradient)
                .padding(.top, showsWeather ? Theme.Spacing.headerNumeralToMeta : 6)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
            .padding(.horizontal, 20)
            .padding(.bottom, 22)

            // A 44pt round glass button floating over the band, the same
            // glass as every round button (`roundGlassSurface`, PR-082).
            // Its glyph is the primary text colour in both modes (the
            // approved frames). Centred where the old
            // 34pt circle was (top 8 + 17, trailing 18 + 17).
            GlassControl(presentsSheet: true,
                         identifier: "settingsGear",
                         accessibilityLabel: "Settings",
                         action: onGearTap) {
                Image(systemName: "gearshape")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.primaryText)
                    .frame(width: Self.gearDiameter, height: Self.gearDiameter)
                    .roundGlassSurface()
            }
            .padding(.top, 3)
            .padding(.trailing, 13)
        }
        .overlay(alignment: .topLeading) {
            if let onAppearanceTap {
                appearanceToggle(action: onAppearanceTap)
                    .padding(.top, 3)
                    .padding(.leading, 13)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        // No background of its own: the temperature band (cool blue / mid
        // amber / hot salmon) and its melt are the dashboard's backdrop
        // (`BandMeltView`), drawn full-screen behind this text and the card
        // list. Content stays in the safe area (a control under the status
        // bar is untappable).
    }

    /// The light/dark toggle: the gear's twin — the same 44pt round glass,
    /// a constant `circle.lefthalf.filled` that turns 180° per tap (no turn
    /// under Reduce Motion); the window crossfades (`AppearanceController`).
    private func appearanceToggle(action: @escaping () -> Void) -> some View {
        GlassControl(identifier: "appearanceToggle",
                     accessibilityLabel: appearance == .light ? "Switch to Dark" : "Switch to Light",
                     action: {
                         if !reduceMotion {
                             withAnimation(Theme.Motion.reveal) { toggleTurn += 180 }
                         }
                         action()
                     }) {
            Image(systemName: "circle.lefthalf.filled")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.primaryText)
                .rotationEffect(.degrees(toggleTurn))
                .frame(width: Self.gearDiameter, height: Self.gearDiameter)
                .roundGlassSurface()
        }
    }

    /// The temperature the band is coloured by — nil (Cool) when the
    /// weather rows are hidden, so no fabricated band either.
    static func bandTemp(currentHour: HourlyWeather?, showsWeather: Bool) -> Double? {
        showsWeather ? currentHour?.temp : nil
    }
}

/// With the Location screen connected, the top line is a button for
/// VoiceOver; without it the line keeps its plain-text role.
private struct OpensLocationTrait: ViewModifier {
    let onOpenLocation: (() -> Void)?

    func body(content: Content) -> some View {
        if let onOpenLocation {
            // A VoiceOver user with a cut name opens the screen directly
            // instead of double-tapping twice (show in full, then open).
            content
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(LocationScreenCopy.headerLocationHint)
                .accessibilityAction(named: LocationScreenCopy.headerOpenLocationAction, onOpenLocation)
        } else {
            content
        }
    }
}

private extension View {
    /// Reports this view's width as it is laid out.
    func readWidth(_ report: @escaping (CGFloat) -> Void) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { report(proxy.size.width) }
                    .onChange(of: proxy.size.width) { _, newWidth in report(newWidth) }
            }
        }
    }

    /// Reports this view's height as it is laid out.
    func readHeight(_ report: @escaping (CGFloat) -> Void) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { report(proxy.size.height) }
                    .onChange(of: proxy.size.height) { _, newHeight in report(newHeight) }
            }
        }
    }

    /// Figma drop shadow on the temperature numeral (radius 6, y 2, black 30%).
    func numeralLegibility() -> some View {
        shadow(color: Theme.shadowInk.opacity(Theme.Fade.numeralShadowOpacity),
               radius: Theme.Fade.numeralShadowRadius,
               y: Theme.Fade.numeralShadowY)
    }
}

#if DEBUG
#Preview("Header") {
    VStack(spacing: 0) {
        HeaderView(locationName: "Dubai",
                   currentHour: PreviewFixtures.forecast.hours.first,
                   timezoneIdentifier: "Asia/Dubai") {}
        Spacer()
    }
    .background(BandMeltView(firstCardTop: 229, temp: 24).ignoresSafeArea())
}

#Preview("Header — Accessibility XXL") {
    VStack(spacing: 0) {
        HeaderView(locationName: "Dubai",
                   currentHour: PreviewFixtures.forecast.hours.first,
                   timezoneIdentifier: "Asia/Dubai") {}
        Spacer()
    }
    .background(BandMeltView(firstCardTop: 229, temp: 24).ignoresSafeArea())
    .environment(\.dynamicTypeSize, .accessibility4)
}

#Preview("Header — no location") {
    VStack(spacing: 0) {
        HeaderView(locationName: nil,
                   currentHour: nil,
                   showsWeather: false) {}
        Spacer()
    }
    .background(BandMeltView(firstCardTop: 229, temp: nil).ignoresSafeArea())
}
#endif
