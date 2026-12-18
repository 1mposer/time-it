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
            // The small buttons exist only while the button is open (and
            // during the closing motion). Kept in the tree while closed, they
            // stayed in the UI-test element tree although accessibility was
            // hidden on them, and a disc scaled to a dot still drew a speck. Drawn behind the "+", so the "+" covers them as they
            // shrink back into its centre.
            if isOpen {
                smallButtons
                    .padding(.trailing, FloatingPlusLayout.edgeMargin + FloatingPlusLayout.smallButtonCentringInset)
                    .padding(.bottom, FloatingPlusLayout.bottomMargin)
                    .transition(smallButtonsTransition)
            }
            placedPlus
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        // Its own accessibility container, so the sort priorities below order
        // only "+", bell, Refresh among themselves. The container carries no
        // identifier; the three buttons keep theirs.
        .accessibilityElement(children: .contain)
    }

    /// The "+" in its closed or its open place. With motion it travels; under
    /// Reduce Motion the two places cross-fade with no travel.
    @ViewBuilder private var placedPlus: some View {
        if reduceMotion {
            if isOpen {
                plusButton(rise: FloatingPlusLayout.riseWhenOpen(showsBell: showsBell))
                    .transition(.opacity)
            } else {
                plusButton(rise: 0)
                    .transition(.opacity)
            }
        } else {
            plusButton(rise: isOpen ? FloatingPlusLayout.riseWhenOpen(showsBell: showsBell) : 0)
                .animation(Theme.Motion.reveal, value: isOpen)
        }
    }

    /// With motion: the small buttons grow out of the closed "+" centre and
    /// shrink back into it — a scale only. Their glass is never faded: a
    /// glass surface under an opacity transition pops in late (the old
    /// bell's flaw, PR-085). Reduce Motion: no travel and no growth, a
    /// cross-fade.
    private var smallButtonsTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .scale(scale: 0, anchor: FloatingPlusLayout.closedPlusCentre(inSmallButtonsFrameWithBell: showsBell))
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

    private var smallButtons: some View {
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
            smallDisc(symbolName: "bell.fill")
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
            smallDisc(symbolName: "arrow.clockwise")
        }
        .accessibilityValue(refreshAccessibilityValue)
        .sensoryFeedback(.impact(weight: .light), trigger: refreshPressCount)
        .accessibilitySortPriority(1)
    }

    private func smallDisc(symbolName: String) -> some View {
        Image(systemName: symbolName)
            .font(.system(size: Self.smallGlyphSize, weight: .semibold))
            .foregroundStyle(Theme.accentBrand)
            .frame(width: FloatingPlusLayout.smallButtonDiameter, height: FloatingPlusLayout.smallButtonDiameter)
            .roundGlassSurface()
            .contentShape(Circle())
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
