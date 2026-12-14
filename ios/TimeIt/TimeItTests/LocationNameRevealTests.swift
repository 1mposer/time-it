import XCTest
@testable import TimeIt

/// The top line's tap-to-show-in-full rules, with the waiting injected so
/// no test waits for real.
@MainActor
final class LocationNameRevealTests: XCTestCase {

    /// Stands in for the clock: each `wait` call parks until the test
    /// lets it finish.
    private final class ManualTimer {
        private(set) var requestedSeconds: [Double] = []
        private var parked: [CheckedContinuation<Void, Never>] = []

        func wait(_ seconds: Double) async {
            requestedSeconds.append(seconds)
            await withCheckedContinuation { parked.append($0) }
        }

        /// Lets every parked timer finish, as if its time had passed.
        func elapseAll() {
            let waiting = parked
            parked = []
            waiting.forEach { $0.resume() }
        }

        /// Lets one timer finish — the 0-based order the timers started in.
        func elapse(timerIndex: Int) {
            parked[timerIndex].resume()
        }
    }

    private func settle() async {
        for _ in 0..<5 { await Task.yield() }
    }

    func testTheDefaultHideDelayIsFiveSeconds() {
        XCTAssertEqual(LocationNameReveal.defaultHideDelayInSeconds, 5)
    }

    func testATapOnACutNameShowsItInFull() {
        let reveal = LocationNameReveal(waitForSeconds: ManualTimer().wait)
        reveal.tapped(nameIsCut: true)
        XCTAssertTrue(reveal.isShowingFullName)
    }

    func testATapOnANameThatIsNotCutDoesNothing() async {
        let timer = ManualTimer()
        let reveal = LocationNameReveal(waitForSeconds: timer.wait)

        reveal.tapped(nameIsCut: false)
        await settle()

        XCTAssertFalse(reveal.isShowingFullName)
        XCTAssertTrue(timer.requestedSeconds.isEmpty, "no timer for a tap that did nothing")
    }

    func testTheFullNameFoldsBackAfterFiveSeconds() async {
        let timer = ManualTimer()
        let reveal = LocationNameReveal(waitForSeconds: timer.wait)

        reveal.tapped(nameIsCut: true)
        await settle()
        XCTAssertEqual(timer.requestedSeconds, [5])
        XCTAssertTrue(reveal.isShowingFullName, "still showing until the time passes")

        timer.elapseAll()
        await settle()

        XCTAssertFalse(reveal.isShowingFullName)
    }

    func testAnotherTapFoldsItBackAtOnce() {
        let reveal = LocationNameReveal(waitForSeconds: ManualTimer().wait)
        reveal.tapped(nameIsCut: true)

        reveal.tapped(nameIsCut: true)

        XCTAssertFalse(reveal.isShowingFullName)
    }

    func testTheOldTimerCannotFoldBackALaterReveal() async {
        let timer = ManualTimer()
        let reveal = LocationNameReveal(waitForSeconds: timer.wait)
        reveal.tapped(nameIsCut: true)     // first reveal, its timer parks
        await settle()
        reveal.tapped(nameIsCut: true)     // folds back
        reveal.tapped(nameIsCut: true)     // second reveal, a second timer parks
        await settle()
        XCTAssertEqual(timer.requestedSeconds.count, 2)

        timer.elapse(timerIndex: 0)        // only the FIRST reveal's time passes
        await settle()
        XCTAssertTrue(reveal.isShowingFullName, "the second reveal keeps its own full 5 seconds")

        timer.elapse(timerIndex: 1)
        await settle()
        XCTAssertFalse(reveal.isShowingFullName)
    }

    func testAChangedNameFoldsTheFullNameBack() {
        let reveal = LocationNameReveal(waitForSeconds: ManualTimer().wait)
        reveal.tapped(nameIsCut: true)

        reveal.hide()

        XCTAssertFalse(reveal.isShowingFullName)
    }
}
