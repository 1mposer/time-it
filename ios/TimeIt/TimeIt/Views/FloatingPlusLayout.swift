import SwiftUI

/// The floating "+" button's sizes, spacing and rules. Test-first stub:
/// every value is a wrong default until the real values land.
enum FloatingPlusLayout {
    static let plusDiameter: CGFloat = 0
    static let smallButtonDiameter: CGFloat = 0
    static let edgeMargin: CGFloat = 0
    static let bottomMargin: CGFloat = 0
    static let betweenSmallButtons: CGFloat = 0
    static let plusToSmallButtons: CGFloat = 0
    static let lastCardToClosedPlus: CGFloat = 0
    static let smallButtonCentringInset: CGFloat = 0

    static var listBottomInset: CGFloat { 0 }

    static func showsBell(notificationsAreOn: Bool) -> Bool {
        true
    }

    static func riseWhenOpen(showsBell: Bool) -> CGFloat {
        0
    }
}

/// The floating "+" button's VoiceOver words. Test-first stub.
enum FloatingPlusCopy {
    static let plusLabel = ""
    static let plusValueClosed = ""
    static let plusValueOpen = ""
    static let plusHintClosed = ""
    static let plusHintOpen = ""
    static let refreshLabel = ""
    static let bellLabel = ""
    static let bellHint = ""
}
