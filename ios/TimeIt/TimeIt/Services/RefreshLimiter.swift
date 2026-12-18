import Foundation

/// Decides whether a refresh makes a call to the server. Test-first stub:
/// it allows every call until the real rules land.
final class RefreshLimiter {
    enum Source {
        case button
        case pull
    }

    static let buttonCallsPerWindow = 0
    static let buttonWindowSeconds: TimeInterval = 0
    static let waitAfterACallSeconds: TimeInterval = 0

    private let now: () -> Date

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    func allowsServerCall(from source: Source) -> Bool {
        true
    }
}
