import SwiftUI

/// The dashboard's floating "+" button (owner, 18 December 2026), drawn over
/// the whole screen and anchored to the bottom trailing corner.
///
/// Closed: one 56pt "+" disc. A tap opens it: the "+" rises and the small
/// buttons appear below it, in this order from the top: "+", the bell (only
/// while notifications are off), Refresh. A tap on "+" while open adds an
/// Activity. A tap outside the three buttons closes it and does nothing
/// else; a scroll or pull closes it and still scrolls (the two modifiers at
/// the end of this file, applied by the screen to its lists and header).
///
/// The view holds no rules of its own: sizes and spacing come from
/// `FloatingPlusLayout`, what the buttons do comes from the closures.
struct FloatingPlusButton: View {
    let isOpen: Bool
    /// The screen's one open-and-close animation.
    let setOpen: (Bool) -> Void
    let showsBell: Bool
    /// True once the opening motion has ended, until the next open or close
    /// starts (`FloatingPlusRestTracker`). The small discs are glass only
    /// while open and at rest; they are solid while they move.
    let smallDiscsAreAtRestOpen: Bool
    /// The time of the last update — it replaces the visible "Updated" text.
    let refreshAccessibilityValue: String
    let onAddActivity: () -> Void
    let onBell: () -> Void
    let onRefresh: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The "+" scales with Dynamic Type like the add capsule's did, capped;
    /// the discs stay 56 and 44 so the touch targets do not move.
    @ScaledMetric(relativeTo: .title2) private var scaledPlusGlyphSize: CGFloat = DashboardLayout.addGlyphSize
    /// Counts Refresh presses: every press gives a haptic, whether or not a
    /// call to the server follows.
    @State private var refreshPressCount = 0
    /// The "+" press feel, as `GlassControl` gives its controls: the lift on
    /// every release, the light tap only when the tap opens a sheet.
    @State private var plusLiftTick = 0
    @State private var plusHapticTick = 0

    private static let smallGlyphSize: CGFloat = 17

    private var plusGlyphSize: CGFloat {
        min(scaledPlusGlyphSize, DashboardLayout.addGlyphMax)
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            placedPlus
            // The small discs' glass, at full size in the open place and
            // never scaled: the system draws glass at a small size with a
            // coloured rim. Always in the tree, so no glass surface is
            // created at the switch; it is switched on at once, and only
            // while open and at rest, under the solid discs drawn above it.
            smallGlassDiscs
                .padding(.trailing, smallButtonsTrailingPadding)
                .padding(.bottom, FloatingPlusLayout.bottomMargin)
                .opacity(smallGlassDiscsAreShown ? 1 : 0)
                .transaction { transaction in
                    transaction.animation = nil
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            // What the small buttons look like while they move: solid discs
            // with their glyphs. Always in the tree. It only draws: it is
            // never a tap target and never an accessibility element.
            smallDiscsDrawing
                .opacity(smallDiscsOpacity)
                .transaction { transaction in
                    if smallDiscsOpacityChangesAtOnce {
                        transaction.animation = nil
                    }
                }
                .padding(.trailing, smallButtonsTrailingPadding)
                .padding(.bottom, FloatingPlusLayout.bottomMargin)
                .scaleEffect(smallDiscsScale,
                             anchor: FloatingPlusLayout.closedPlusCentre(inSmallButtonsFrameWithBell: showsBell))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            // What the small buttons do. Present only while open, so a closed
            // button has no bell and no Refresh for VoiceOver or UI tests.
            // They draw nothing themselves, so inserting them shows nothing.
            if isOpen {
                smallButtonTargets
                    .padding(.trailing, smallButtonsTrailingPadding)
                    .padding(.bottom, FloatingPlusLayout.bottomMargin)
                    .transition(.identity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        // Its own accessibility container, so the sort priorities below order
        // only "+", bell, Refresh among themselves. The container carries no
        // identifier; the three buttons keep theirs.
        .accessibilityElement(children: .contain)
    }

    /// The "+" in its closed or its open place. With motion it travels on
    /// the reveal spring. Under Reduce Motion it must change place at once,
    /// and the system moves a glass view to a new place late, so there the
    /// "+" is drawn at both places and shown at one
    /// (`placedPlusWithoutMotion`).
    @ViewBuilder
    private var placedPlus: some View {
        if reduceMotion {
            placedPlusWithoutMotion
        } else {
            placedAtPlusPlace(plusButton { plusGlassFace }, rise: plusRise)
                .animation(Theme.Motion.reveal, value: isOpen)
        }
    }

    private var plusRise: CGFloat {
        isOpen ? FloatingPlusLayout.riseWhenOpen(showsBell: showsBell) : 0
    }

    /// Under Reduce Motion: one drawn "+" disc in each place, both always in
    /// the tree with their glass, so no glass surface is created or moved;
    /// only their opacity changes, at once. Over them, one button that draws
    /// nothing changes place: the only accessibility element and tap target.
    /// The drawn glass does not react to a touch, which lands on that button.
    private var placedPlusWithoutMotion: some View {
        ZStack(alignment: .bottomTrailing) {
            placedAtPlusPlace(drawnPlusDisc, rise: 0)
                .opacity(isOpen ? 0 : 1)
            placedAtPlusPlace(drawnPlusDisc, rise: FloatingPlusLayout.riseWhenOpen(showsBell: showsBell))
                .opacity(isOpen ? 1 : 0)
            placedAtPlusPlace(plusButton { plusTouchArea }, rise: plusRise)
        }
        .transaction { transaction in
            transaction.animation = nil
        }
    }

    /// A drawn "+" disc: no tap target, no accessibility element.
    private var drawnPlusDisc: some View {
        DrawnSymbol(systemName: "plus", pointSize: plusGlyphSize, color: Theme.accentBrand)
            .frame(width: FloatingPlusLayout.plusDiameter, height: FloatingPlusLayout.plusDiameter)
            .roundGlassSurface(edge: .systemOnly)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// The "+" button's touch area under Reduce Motion: the disc's circle,
    /// drawing nothing.
    private var plusTouchArea: some View {
        Color.clear
            .frame(width: FloatingPlusLayout.plusDiameter, height: FloatingPlusLayout.plusDiameter)
            .contentShape(Circle())
    }

    /// The small buttons sit on the "+" disc's centre line: the page margin
    /// plus half the difference between the two diameters.
    private var smallButtonsTrailingPadding: CGFloat {
        FloatingPlusLayout.edgeMargin + FloatingPlusLayout.smallButtonCentringInset
    }

    /// With motion the small discs grow out of the closed "+" centre and
    /// shrink back into it. Closed, the scale is exactly 0, so nothing of
    /// them is drawn. Under Reduce Motion they keep their size and fade
    /// instead.
    private var smallDiscsScale: CGFloat {
        if reduceMotion || isOpen {
            return 1
        }
        return 0
    }

    /// Solid discs may fade; glass is never faded, because the system draws
    /// a fading glass surface late.
    private var smallDiscsOpacity: Double {
        isOpen ? 1 : 0
    }

    /// With motion, opening shows the discs at once (the scale carries the
    /// growth) and closing fades them on the same spring as the scale, so
    /// the spring's last frames, which leave them a point or two wide, show
    /// nothing of their white fill. Under
    /// Reduce Motion, opening fades them in and closing takes them away at
    /// once, so they never fade inside the "+" that has just arrived in its
    /// closed place.
    private var smallDiscsOpacityChangesAtOnce: Bool {
        reduceMotion ? !isOpen : isOpen
    }

    private var smallGlassDiscsAreShown: Bool {
        isOpen && smallDiscsAreAtRestOpen
    }

    /// The solid fill and edge over the glass: shown while the discs move,
    /// faded out over the glass once it is on, back at once when it goes.
    private var smallSolidDiscSurfaceOpacity: Double {
        smallGlassDiscsAreShown ? 0 : 1
    }

    private var smallSolidDiscSurfaceAnimation: Animation? {
        smallGlassDiscsAreShown ? Self.solidToGlassFade : nil
    }

    private static let solidToGlassFade = Animation.easeOut(duration: 0.15)

    // MARK: Open and close

    private func open() { setOpen(true) }

    private func close() { setOpen(false) }

    private func plusTapped() {
        if isOpen {
            addActivity()
        } else {
            open()
        }
    }

    private func addActivity() {
        onAddActivity()
        close()
    }

    // MARK: Parts

    /// The "+" place: the page margins, raised by `rise`.
    private func placedAtPlusPlace<Placed: View>(_ placed: Placed, rise: CGFloat) -> some View {
        placed
            .padding(.trailing, FloatingPlusLayout.edgeMargin)
            .padding(.bottom, FloatingPlusLayout.bottomMargin)
            .offset(y: -rise)
    }

    /// The "+" disc with its glass, the face of the button that travels.
    private var plusGlassFace: some View {
        Image(systemName: "plus")
            .font(.system(size: plusGlyphSize, weight: .semibold))
            .foregroundStyle(Theme.accentBrand)
            .frame(width: FloatingPlusLayout.plusDiameter, height: FloatingPlusLayout.plusDiameter)
            .roundGlassSurface(edge: .systemOnly)
            .contentShape(Circle())
    }

    /// The "+" button around `face`: the press feel, the haptic and every
    /// accessibility detail. A plain button with `GlassControl`'s press
    /// feel, not a `GlassControl` itself: that one wraps its glass in a
    /// glass container of its own, and inside one the system draws the
    /// travelling disc's glass a step behind its edge.
    private func plusButton<Face: View>(@ViewBuilder face: () -> Face) -> some View {
        let faceView = face()
        return Button {
            plusLiftTick += 1
            // The light tap only when the tap adds an Activity (opens a
            // sheet). Read before the tap changes the state.
            if isOpen {
                plusHapticTick += 1
            }
            plusTapped()
        } label: {
            faceView
                .liftOnRelease(trigger: plusLiftTick)
                .contentShape(Rectangle())
        }
        .buttonStyle(MovingButtonPressStyle())
        .sensoryFeedback(.impact(weight: .light), trigger: plusHapticTick)
        .accessibilityIdentifier("floatingPlus")
        .accessibilityLabel(FloatingPlusCopy.plusLabel)
        .accessibilityValue(isOpen ? FloatingPlusCopy.plusValueOpen : FloatingPlusCopy.plusValueClosed)
        .accessibilityHint(isOpen ? FloatingPlusCopy.plusHintOpen : FloatingPlusCopy.plusHintClosed)
        // Works in both states: adds an Activity without opening first.
        .accessibilityAction(named: FloatingPlusCopy.plusLabel) { addActivity() }
        .accessibilityAction(.escape) { close() }
        // Reading order: "+", bell, Refresh.
        .accessibilitySortPriority(3)
    }

    /// The two glass discs, without glyphs, bell above Refresh, in one glass
    /// container: the system renders the two together, with one shadow
    /// pass and no lit edge of its own on each.
    private var smallGlassDiscs: some View {
        GlassGroup(spacing: 0) {
            VStack(spacing: FloatingPlusLayout.betweenSmallButtons) {
                if showsBell {
                    smallGlassDisc
                }
                smallGlassDisc
            }
        }
    }

    private var smallGlassDisc: some View {
        Color.clear
            .frame(width: FloatingPlusLayout.smallButtonDiameter, height: FloatingPlusLayout.smallButtonDiameter)
            .roundGlassSurface(edge: .overGlass)
    }

    /// The two solid discs with their glyphs, bell above Refresh.
    private var smallDiscsDrawing: some View {
        VStack(spacing: FloatingPlusLayout.betweenSmallButtons) {
            if showsBell {
                smallDisc(symbolName: "bell.fill")
            }
            smallDisc(symbolName: "arrow.clockwise")
        }
    }

    /// The two buttons, each exactly over its disc, bell above Refresh.
    private var smallButtonTargets: some View {
        VStack(spacing: FloatingPlusLayout.betweenSmallButtons) {
            if showsBell {
                bellButton
            }
            refreshButton
        }
    }

    private var bellButton: some View {
        GlassControl(presentsSheet: true,
                     identifier: "floatingPlus.bell",
                     accessibilityLabel: FloatingPlusCopy.bellLabel,
                     action: {
                         onBell()
                         close()
                     }) {
            smallButtonTouchArea
        }
        .accessibilityHint(FloatingPlusCopy.bellHint)
        .accessibilitySortPriority(2)
    }

    private var refreshButton: some View {
        GlassControl(identifier: "floatingPlus.refresh",
                     accessibilityLabel: FloatingPlusCopy.refreshLabel,
                     action: {
                         refreshPressCount += 1
                         onRefresh()
                     }) {
            smallButtonTouchArea
        }
        .accessibilityValue(refreshAccessibilityValue)
        .sensoryFeedback(.impact(weight: .light), trigger: refreshPressCount)
        .accessibilitySortPriority(1)
    }

    /// A small button's touch area: the disc's 44pt circle, drawing nothing
    /// (the disc under it is drawn by `smallDiscsDrawing`).
    private var smallButtonTouchArea: some View {
        Color.clear
            .frame(width: FloatingPlusLayout.smallButtonDiameter, height: FloatingPlusLayout.smallButtonDiameter)
            .contentShape(Circle())
    }

    /// A solid disc in the glass's rest tone (white in light, the raised
    /// fill in dark) with the glass's edge. The glyph stays when the
    /// surface fades out over the glass.
    private func smallDisc(symbolName: String) -> some View {
        DrawnSymbol(systemName: symbolName, pointSize: Self.smallGlyphSize, color: Theme.accentBrand)
            .frame(width: FloatingPlusLayout.smallButtonDiameter, height: FloatingPlusLayout.smallButtonDiameter)
            .background {
                ZStack {
                    Circle().fill(Theme.cardBackground)
                    Circle().fill(Theme.raisedControlFill)
                    Circle().strokeBorder(Theme.raisedControlStroke,
                                          lineWidth: Theme.raisedControlStrokeWidth)
                }
                .opacity(smallSolidDiscSurfaceOpacity)
                .animation(smallSolidDiscSurfaceAnimation, value: smallSolidDiscSurfaceOpacity)
            }
    }
}

/// An SF Symbol drawn into a canvas, so it is a picture only: an `Image` of
/// a symbol stays an accessibility element named by the symbol
/// ("Notifications", "Refresh") even under `accessibilityHidden`. The
/// buttons over the discs carry the names.
private struct DrawnSymbol: View {
    let systemName: String
    let pointSize: CGFloat
    let color: Color

    private static let symbolTag = "symbol"

    var body: some View {
        Canvas { context, size in
            guard let symbol = context.resolveSymbol(id: Self.symbolTag) else { return }
            context.draw(symbol, at: CGPoint(x: size.width / 2, y: size.height / 2), anchor: .center)
        } symbols: {
            Image(systemName: systemName)
                .font(.system(size: pointSize, weight: .semibold))
                .foregroundStyle(color)
                .tag(Self.symbolTag)
        }
        .accessibilityHidden(true)
    }
}

/// `PressStyle`'s press feel for a button that changes place when tapped:
/// the same scale on touch-down and the same release spring, but the spring
/// is kept to the press scale (`animation(_:body:)`, iOS 17). `PressStyle`
/// gives it to every change inside the button in the update where the
/// press ends, and the "+" changes place in that same update, so its move
/// follows the reveal spring alone.
private struct MovingButtonPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && !reduceMotion
        return configuration.label
            .animation(configuration.isPressed ? nil : Theme.Motion.pressRelease) { content in
                content.scaleEffect(pressed ? Theme.Motion.pressScale : 1)
            }
    }
}

// MARK: Outside taps and scrolls (owner, 18 December 2026)

/// How far (points) a list must move before it counts as a scroll.
private let scrollStartDistance: CGFloat = 4

extension View {
    /// For the content INSIDE a `ScrollView`. While the button is open its
    /// taps do nothing (a tap outside the three buttons only closes it), and
    /// the list moving closes it. The ScrollView itself is never covered, so
    /// the same swipe still scrolls and a pull still pulls. The move is read
    /// from the content's frame in the scroll view's space, which works from
    /// iOS 17 (the project's target).
    func closesFloatingPlusWhenScrolled(isOpen: Bool, onClose: @escaping () -> Void) -> some View {
        modifier(ClosesFloatingPlusWhenScrolled(isOpen: isOpen, onClose: onClose))
    }

    /// For the `ScrollView` itself: a tap on it while the button is open
    /// closes it. Card taps are off while open (above), so the tap lands here.
    /// Closed: `.subviews` leaves every gesture of the list's own views running.
    func closesFloatingPlusOnTap(isOpen: Bool, onClose: @escaping () -> Void) -> some View {
        self.contentShape(Rectangle())
            .gesture(TapGesture().onEnded { onClose() }, including: isOpen ? .all : .subviews)
    }

    /// For a screen part that never scrolls (the header): while open, a tap
    /// on it only closes the button.
    func closesFloatingPlusOnTapAndBlocksTaps(isOpen: Bool, onClose: @escaping () -> Void) -> some View {
        overlay {
            if isOpen {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { onClose() }
                    .accessibilityHidden(true)
            }
        }
    }
}

private struct ClosesFloatingPlusWhenScrolled: ViewModifier {
    let isOpen: Bool
    let onClose: () -> Void

    @State private var contentTopInScrollView: CGFloat = 0
    @State private var contentTopWhenOpened: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(!isOpen)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .scrollView).minY } action: { newTop in
                contentTopInScrollView = newTop
                if isOpen, abs(newTop - contentTopWhenOpened) > scrollStartDistance {
                    onClose()
                }
            }
            .onChange(of: isOpen) { _, nowOpen in
                if nowOpen { contentTopWhenOpened = contentTopInScrollView }
            }
    }
}
