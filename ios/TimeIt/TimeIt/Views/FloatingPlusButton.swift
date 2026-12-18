import SwiftUI

/// The dashboard's floating "+" button (owner, 18 December 2026), drawn over
/// the whole screen and anchored to the bottom trailing corner.
///
/// Closed: one 56pt "+" disc. A tap opens it: the "+" rises and the small
/// buttons appear below it, in this order from the top: "+", the bell (only
/// while notifications are off), Refresh. A tap on "+" while open adds an
/// Activity. A tap outside the three buttons, or the start of a scroll,
/// closes it and does nothing else.
///
/// The view holds no rules of its own: sizes and spacing come from
/// `FloatingPlusLayout`, what the buttons do comes from the closures.
struct FloatingPlusButton: View {
    @Binding var isOpen: Bool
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
    /// How far a drag must travel before it counts as the start of a scroll.
    private static let scrollStartDistance: CGFloat = 8

    private var plusGlyphSize: CGFloat {
        min(scaledPlusGlyphSize, DashboardLayout.addGlyphMax)
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if isOpen {
                outsideCatcher
            }
            plusButton
                .padding(.trailing, FloatingPlusLayout.edgeMargin)
                .padding(.bottom, FloatingPlusLayout.bottomMargin)
                .offset(y: isOpen ? -FloatingPlusLayout.riseWhenOpen(showsBell: showsBell) : 0)
                // Reduce Motion: no travel — the "+" changes place at once
                // while the small buttons cross-fade.
                .animation(plusTravelAnimation, value: isOpen)
            if isOpen {
                smallButtons
                    .padding(.trailing, FloatingPlusLayout.edgeMargin + FloatingPlusLayout.smallButtonCentringInset)
                    .padding(.bottom, FloatingPlusLayout.bottomMargin)
                    .transition(smallButtonsTransition)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }

    // MARK: Open and close

    private func open() {
        withAnimation(Theme.Motion.reveal(reduceMotion: reduceMotion)) { isOpen = true }
    }

    private func close() {
        withAnimation(Theme.Motion.reveal(reduceMotion: reduceMotion)) { isOpen = false }
    }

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

    /// Nil under Reduce Motion: the "+" does not travel.
    private var plusTravelAnimation: Animation? {
        reduceMotion ? nil : Theme.Motion.reveal
    }

    private var smallButtonsTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.6, anchor: .top))
    }

    // MARK: Parts

    /// Fills the screen behind the three buttons while open, so a tap outside
    /// them closes the button and reaches nothing else, and a drag (the start
    /// of a scroll or a pull) closes it.
    private var outsideCatcher: some View {
        Color.clear
            .contentShape(Rectangle())
            .ignoresSafeArea()
            .onTapGesture { close() }
            .gesture(DragGesture(minimumDistance: Self.scrollStartDistance).onChanged { _ in close() })
            .accessibilityHidden(true)
    }

    private var plusButton: some View {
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
