import Foundation

/// Decides whether a refresh makes a call to the server (owner rulings, 17
/// and 18 December 2026). The dashboard gives a haptic on every press and
/// every pull; this type only says whether a call follows.
///
/// - The Refresh button makes at most `buttonCallsPerWindow` calls inside a
///   window of `buttonWindowSeconds` that starts at the first press. A pull
///   on the list does not count for this limit.
/// - After any call, from the button or from a pull, another press or pull
///   inside `waitAfterACallSeconds` makes no call. One rule, one clock.
///
/// Held in memory only: a restart of the app starts fresh. The clock is
/// injected so the rules are tested without waiting.
final class RefreshLimiter {
    enum Source {
        case button
        case pull
    }

    static let buttonCallsPerWindow = 2
    static let buttonWindowSeconds: TimeInterval = 60 * 60
    static let waitAfterACallSeconds: TimeInterval = 60

    private let now: () -> Date
    /// When the current 60-minute window opened: the first button press
    /// after the previous window ended (a press that waited still opens it).
    private var buttonWindowStart: Date?
    /// Calls the button made inside the current window. A press that made
    /// no call does not use one up.
    private var buttonCallsInWindow = 0
    /// The last call from either source; the 60-second wait counts from it.
    private var lastCallDate: Date?

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    /// True when the press or pull may call the server. A true answer is
    /// recorded as a call, so ask once per press or pull.
    func allowsServerCall(from source: Source) -> Bool {
        let moment = now()

        var buttonLimitAllowsCall = true
        if source == .button {
            startNewButtonWindowIfNeeded(at: moment)
            buttonLimitAllowsCall = buttonCallsInWindow < Self.buttonCallsPerWindow
        }

        let waitIsOver: Bool
        if let lastCallDate {
            waitIsOver = moment.timeIntervalSince(lastCallDate) >= Self.waitAfterACallSeconds
        } else {
            waitIsOver = true
        }

        guard buttonLimitAllowsCall, waitIsOver else { return false }

        lastCallDate = moment
        if source == .button {
            buttonCallsInWindow += 1
        }
        return true
    }

    private func startNewButtonWindowIfNeeded(at moment: Date) {
        if let buttonWindowStart,
           moment.timeIntervalSince(buttonWindowStart) < Self.buttonWindowSeconds {
            return
        }
        buttonWindowStart = moment
        buttonCallsInWindow = 0
    }
}
