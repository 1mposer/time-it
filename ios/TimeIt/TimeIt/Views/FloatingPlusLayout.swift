import SwiftUI

/// The floating "+" button's sizes, spacing and rules (owner, 18 December
/// 2026). Positions come from these tokens, never from literals in the view.
///
/// Spacing follows the owner's rule (`rad-spacing`): a parent level gets
/// about 1.4 times its child level, snapped to the 4/8 grid.
enum FloatingPlusLayout {
    /// The "+" disc and the two small discs (the approved sizes; the sketch
    /// sizes were rejected).
    static let plusDiameter: CGFloat = 56
    static let smallButtonDiameter: CGFloat = 44

    /// Level 0: the button group to the screen's right edge and to the
    /// bottom safe area. The approved page margin — a declared deviation
    /// from the rule's 24.
    static let edgeMargin = RethinkLayout.margin
    static let bottomMargin = RethinkLayout.Grid.x4
    /// Level 2 (the base): the bell to Refresh.
    static let betweenSmallButtons = RethinkLayout.Grid.x3
    /// Level 1: 12 x 1.4 = 16.8, snapped to 16.
    static let plusToSmallButtons = RethinkLayout.Grid.x4
    /// Level 0: 16 x 1.4 = 22.4, snapped to 24 — the last card to the
    /// closed "+".
    static let lastCardToClosedPlus = RethinkLayout.Grid.x6

    /// The extra trailing room that puts a small disc's centre on the "+"
    /// disc's centre line. Derived, not chosen: (56 - 44) / 2.
    static let smallButtonCentringInset = (plusDiameter - smallButtonDiameter) / 2

    /// The list's bottom inset: the closed "+" and its margin above the safe
    /// area, plus the gap below the last card. Opening the button does not
    /// change it.
    static var listBottomInset: CGFloat {
        plusDiameter + bottomMargin + lastCardToClosedPlus
    }

    /// The bell is in the open button exactly when notifications are off.
    /// The old "Don't show again" choice no longer matters (owner ruling 9).
    static func showsBell(notificationsAreOn: Bool) -> Bool {
        !notificationsAreOn
    }

    /// How far the "+" rises when the button opens: the gap, then the small
    /// buttons stacked with their gap (116 with the bell, 60 without).
    static func riseWhenOpen(showsBell: Bool) -> CGFloat {
        let smallButtonCount: CGFloat = showsBell ? 2 : 1
        let gapsBetweenSmallButtons = smallButtonCount - 1
        return plusToSmallButtons
            + smallButtonCount * smallButtonDiameter
            + gapsBetweenSmallButtons * betweenSmallButtons
    }

    /// The closed "+" disc's centre inside the small buttons' frame (their
    /// stack plus its trailing and bottom margins), as a unit point. The
    /// small buttons grow out of this point on opening and shrink back into
    /// it on closing, so the closed "+" covers them at the end.
    static func closedPlusCentre(inSmallButtonsFrameWithBell showsBell: Bool) -> UnitPoint {
        let frameWidth = edgeMargin + smallButtonCentringInset + smallButtonDiameter
        let smallButtonsStackHeight = riseWhenOpen(showsBell: showsBell) - plusToSmallButtons
        let frameHeight = bottomMargin + smallButtonsStackHeight
        let plusCentreFromTrailingEdge = edgeMargin + plusDiameter / 2
        let plusCentreFromBottomEdge = bottomMargin + plusDiameter / 2
        return UnitPoint(x: 1 - plusCentreFromTrailingEdge / frameWidth,
                         y: 1 - plusCentreFromBottomEdge / frameHeight)
    }
}

/// Whether the open floating "+" has finished its opening motion, so its
/// small discs may turn from solid to glass (owner: glass when at rest).
/// Each open or close is a new motion with its own number, and only the
/// newest motion's completion may set "at rest".
struct FloatingPlusRestTracker {
    private(set) var isAtRestOpen = false
    private var newestMotionNumber = 0

    /// Called in the update that starts an open or a close. Returns the
    /// number the motion's completion must give back.
    mutating func motionStarted() -> Int {
        newestMotionNumber += 1
        isAtRestOpen = false
        return newestMotionNumber
    }

    /// The completion of motion `motionNumber`. `isOpenNow` is the button's
    /// state at that moment. A completion of an older motion arrives late
    /// when a close or open interrupts it; it changes nothing.
    mutating func motionEnded(motionNumber: Int, isOpenNow: Bool) {
        guard motionNumber == newestMotionNumber else { return }
        isAtRestOpen = isOpenNow
    }
}

/// What VoiceOver reads on the floating "+" button (owner-approved words).
enum FloatingPlusCopy {
    static let plusLabel = AddActivityCopy.buttonTitle
    static let plusValueClosed = "Closed"
    static let plusValueOpen = "Open"
    static let plusHintClosed = "Shows Refresh and notifications"
    static let plusHintOpen = "Adds an Activity"
    static let refreshLabel = "Refresh forecast"
    static let bellLabel = "Turn on notifications"
    static let bellHint = "Opens Settings"
}
