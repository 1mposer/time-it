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

    private static let smallGlyphSize: CGFloat = 17

    private var plusGlyphSize: CGFloat {
        min(scaledPlusGlyphSize, DashboardLayout.addGlyphMax)
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            placedPlus
            // What the small buttons look like. Always in the tree, so no
            // glass surface is ever created in the middle of the motion (a
            // newly created glass disc flashed as it came out from under the
            // "+"). It only draws: it is never a tap target and never an
            // accessibility element. Above the "+", as in the build whose
            // opening showed no flash.
            smallDiscsDrawing
                .padding(.trailing, smallButtonsTrailingPadding)
                .padding(.bottom, FloatingPlusLayout.bottomMargin)
                .scaleEffect(smallDiscsScale,
                             anchor: FloatingPlusLayout.closedPlusCentre(inSmallButtonsFrameWithBell: showsBell))
                .opacity(smallDiscsOpacity)
                .transaction { transaction in
                    // Reduce Motion: closing takes the small discs away at
                    // once, so they never fade inside the "+" that has just
                    // arrived in its closed place.
                    if reduceMotion && !isOpen {
                        transaction.animation = nil
                    }
                }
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
    /// the reveal spring. Under Reduce Motion it changes place at once: a
    /// cross-fade of the "+" showed two glass discs, one inside the other.
    private var placedPlus: some View {
        plusButton(rise: isOpen ? FloatingPlusLayout.riseWhenOpen(showsBell: showsBell) : 0)
            .animation(reduceMotion ? nil : Theme.Motion.reveal, value: isOpen)
    }

    /// The small buttons sit on the "+" disc's centre line: the page margin
    /// plus half the difference between the two diameters.
    private var smallButtonsTrailingPadding: CGFloat {
        FloatingPlusLayout.edgeMargin + FloatingPlusLayout.smallButtonCentringInset
    }

    /// With motion the small discs grow out of the closed "+" centre and
    /// shrink back into it, a scale only: their glass is never faded (a
    /// faded glass surface pops in late, the old bell's flaw). Closed, the
    /// scale is exactly 0, so nothing of them is drawn. Under Reduce Motion
    /// they keep their size and fade instead.
    private var smallDiscsScale: CGFloat {
        if reduceMotion || isOpen {
            return 1
        }
        return 0
    }

    private var smallDiscsOpacity: Double {
        if reduceMotion && !isOpen {
            return 0
        }
        return 1
    }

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

    private func plusButton(rise: CGFloat) -> some View {
        plusDisc
            .padding(.trailing, FloatingPlusLayout.edgeMargin)
            .padding(.bottom, FloatingPlusLayout.bottomMargin)
            .offset(y: -rise)
    }

    private var plusDisc: some View {
        // The light tap only when the tap adds an Activity (opens a sheet).
        GlassControl(presentsSheet: isOpen,
                     identifier: "floatingPlus",
                     accessibilityLabel: FloatingPlusCopy.plusLabel,
                     action: plusTapped) {
            Image(systemName: "plus")
                .font(.system(size: plusGlyphSize, weight: .semibold))
                .foregroundStyle(Theme.accentBrand)
                .frame(width: FloatingPlusLayout.plusDiameter, height: FloatingPlusLayout.plusDiameter)
                .roundGlassSurface()
                .contentShape(Circle())
        }
        .accessibilityValue(isOpen ? FloatingPlusCopy.plusValueOpen : FloatingPlusCopy.plusValueClosed)
        .accessibilityHint(isOpen ? FloatingPlusCopy.plusHintOpen : FloatingPlusCopy.plusHintClosed)
        // Works in both states: adds an Activity without opening first.
        .accessibilityAction(named: FloatingPlusCopy.plusLabel) { addActivity() }
        .accessibilityAction(.escape) { close() }
        // Reading order: "+", bell, Refresh.
        .accessibilitySortPriority(3)
    }

    /// The two glass discs with their glyphs, bell above Refresh.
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

    private func smallDisc(symbolName: String) -> some View {
        Image(systemName: symbolName)
            .font(.system(size: Self.smallGlyphSize, weight: .semibold))
            .foregroundStyle(Theme.accentBrand)
            .frame(width: FloatingPlusLayout.smallButtonDiameter, height: FloatingPlusLayout.smallButtonDiameter)
            .roundGlassSurface()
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
