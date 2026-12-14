import Foundation

/// The main screen's top line shows at most two lines. A tap on a name that
/// is cut shows it in full; it folds back after `hideDelay` seconds, or on
/// the next tap. A name that is not cut ignores taps. The view reports
/// whether the name is cut; this holds the rest, with the waiting injected
/// so tests never wait for real.
@MainActor
final class LocationNameReveal: ObservableObject {
    static let hideDelaySeconds: Double = 5

    @Published private(set) var isShowingFullName = false

    private let hideDelaySeconds: Double
    private let sleep: (Double) async -> Void
    /// Bumped on every reveal and hide, so a waiting timer that has been
    /// overtaken (the person tapped again) does nothing when it wakes.
    private var revealGeneration = 0
    private var hideTimer: Task<Void, Never>?

    init(hideDelaySeconds: Double = LocationNameReveal.hideDelaySeconds,
         sleep: @escaping (Double) async -> Void = { seconds in
             try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
         }) {
        self.hideDelaySeconds = hideDelaySeconds
        self.sleep = sleep
    }

    /// A tap on the name. `nameIsCut`: whether the two-line limit hides
    /// part of it right now.
    func tapped(nameIsCut: Bool) {
        if isShowingFullName {
            hide()
            return
        }
        guard nameIsCut else { return }
        isShowingFullName = true
        revealGeneration += 1
        let generation = revealGeneration
        hideTimer = Task { [weak self] in
            guard let self else { return }
            await self.sleep(self.hideDelaySeconds)
            if self.revealGeneration == generation { self.hide() }
        }
    }

    /// Folds the name back at once (also used when the name itself changes).
    func hide() {
        revealGeneration += 1
        hideTimer?.cancel()
        hideTimer = nil
        isShowingFullName = false
    }
}
