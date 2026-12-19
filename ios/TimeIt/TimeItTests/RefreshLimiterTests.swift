import XCTest
@testable import TimeIt

/// The refresh rules (owner, 17 and 18 December 2026), tested without a
/// screen against a clock the test moves by hand:
/// - The Refresh button makes at most 2 calls to the server in a window of
///   60 minutes that starts at the first press. A pull does not count.
/// - After any call (button or pull), another press or pull inside 60
///   seconds makes no call.
final class RefreshLimiterTests: XCTestCase {
    private var currentDate = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeLimiter() -> RefreshLimiter {
        RefreshLimiter(now: { [unowned self] in self.currentDate })
    }

    private func advance(bySeconds seconds: TimeInterval) {
        currentDate = currentDate.addingTimeInterval(seconds)
    }

    // MARK: The button's limit: 2 calls per 60-minute window

    func testTheFirstButtonPressMakesACall() {
        let limiter = makeLimiter()
        XCTAssertTrue(limiter.allowsServerCall(from: .button))
    }

    func testTheSecondButtonPressAfterTheWaitMakesACall() {
        let limiter = makeLimiter()
        XCTAssertTrue(limiter.allowsServerCall(from: .button))
        advance(bySeconds: 61)
        XCTAssertTrue(limiter.allowsServerCall(from: .button))
    }

    func testTheThirdButtonPressInsideTheWindowMakesNoCall() {
        let limiter = makeLimiter()
        _ = limiter.allowsServerCall(from: .button)
        advance(bySeconds: 61)
        _ = limiter.allowsServerCall(from: .button)
        advance(bySeconds: 61)
        XCTAssertFalse(limiter.allowsServerCall(from: .button), "the third press: haptic only")
        advance(bySeconds: 600)
        XCTAssertFalse(limiter.allowsServerCall(from: .button), "still inside the 60 minutes")
    }

    func testAButtonPressAfterTheWindowMakesACallAndStartsANewWindow() {
        let limiter = makeLimiter()
        _ = limiter.allowsServerCall(from: .button)           // first press: window starts at second 0
        advance(bySeconds: 61)
        _ = limiter.allowsServerCall(from: .button)           // second call, second 61
        advance(bySeconds: 3_599 - 61)                         // second 3599: one second before the window ends
        XCTAssertFalse(limiter.allowsServerCall(from: .button), "second 3599 is still inside the window")
        advance(bySeconds: 1)                                  // second 3600: the window is over
        XCTAssertTrue(limiter.allowsServerCall(from: .button), "a new window opens with a call")
        advance(bySeconds: 61)
        XCTAssertTrue(limiter.allowsServerCall(from: .button), "and it has two calls again")
        advance(bySeconds: 61)
        XCTAssertFalse(limiter.allowsServerCall(from: .button), "then the limit applies again")
    }

    // MARK: The 60-second wait

    func testAPressInsideSixtySecondsOfACallMakesNoCall() {
        let limiter = makeLimiter()
        XCTAssertTrue(limiter.allowsServerCall(from: .button))
        advance(bySeconds: 59)
        XCTAssertFalse(limiter.allowsServerCall(from: .button), "59 seconds: still waiting")
        advance(bySeconds: 1)
        XCTAssertTrue(limiter.allowsServerCall(from: .button), "60 seconds: the wait is over")
    }

    func testAPressThatWaitedDoesNotUseUpTheTwoCalls() {
        let limiter = makeLimiter()
        XCTAssertTrue(limiter.allowsServerCall(from: .button))
        advance(bySeconds: 10)
        XCTAssertFalse(limiter.allowsServerCall(from: .button), "inside the wait: no call")
        advance(bySeconds: 60)
        XCTAssertTrue(limiter.allowsServerCall(from: .button), "the second call is still there")
        advance(bySeconds: 61)
        XCTAssertFalse(limiter.allowsServerCall(from: .button), "the third is not")
    }

    func testABlockedPullDoesNotRestartTheWait() {
        let limiter = makeLimiter()
        XCTAssertTrue(limiter.allowsServerCall(from: .pull))
        advance(bySeconds: 30)
        XCTAssertFalse(limiter.allowsServerCall(from: .pull))
        advance(bySeconds: 30)
        XCTAssertTrue(limiter.allowsServerCall(from: .pull), "60 seconds after the call, not after the blocked pull")
    }

    // MARK: One rule, one clock for the button and the pull

    func testAPullInsideSixtySecondsOfAButtonCallMakesNoCall() {
        let limiter = makeLimiter()
        XCTAssertTrue(limiter.allowsServerCall(from: .button))
        advance(bySeconds: 30)
        XCTAssertFalse(limiter.allowsServerCall(from: .pull))
        advance(bySeconds: 30)
        XCTAssertTrue(limiter.allowsServerCall(from: .pull))
    }

    func testAButtonPressInsideSixtySecondsOfAPullCallMakesNoCall() {
        let limiter = makeLimiter()
        XCTAssertTrue(limiter.allowsServerCall(from: .pull))
        advance(bySeconds: 30)
        XCTAssertFalse(limiter.allowsServerCall(from: .button))
        advance(bySeconds: 30)
        XCTAssertTrue(limiter.allowsServerCall(from: .button))
    }

    // MARK: A pull does not count for the button's limit

    func testPullsNeverUseUpTheButtonsTwoCalls() {
        let limiter = makeLimiter()
        for pullNumber in 1...4 {
            XCTAssertTrue(limiter.allowsServerCall(from: .pull), "pull \(pullNumber)")
            advance(bySeconds: 61)
        }
        XCTAssertTrue(limiter.allowsServerCall(from: .button), "button call 1 after four pulls")
        advance(bySeconds: 61)
        XCTAssertTrue(limiter.allowsServerCall(from: .button), "button call 2")
        advance(bySeconds: 61)
        XCTAssertFalse(limiter.allowsServerCall(from: .button), "button press 3: no call")
        XCTAssertTrue(limiter.allowsServerCall(from: .pull), "a pull still calls: it is not limited by the button's count")
    }

    /// Pulls that call inside an open window, between the two button calls:
    /// if a pull counted toward the button's two calls, the second press
    /// would be refused.
    func testPullsInsideAnOpenWindowDoNotUseUpTheButtonsSecondCall() {
        let limiter = makeLimiter()
        XCTAssertTrue(limiter.allowsServerCall(from: .button), "second 0: button call 1 opens the window")
        advance(bySeconds: 61)
        XCTAssertTrue(limiter.allowsServerCall(from: .pull), "second 61: a pull calls, the wait is over")
        advance(bySeconds: 61)
        XCTAssertTrue(limiter.allowsServerCall(from: .pull), "second 122: another pull calls")
        advance(bySeconds: 61)
        XCTAssertTrue(limiter.allowsServerCall(from: .button),
                      "second 183, same window: button call 2 is still there after two pull calls")
        advance(bySeconds: 61)
        XCTAssertFalse(limiter.allowsServerCall(from: .button), "second 244: button press 3 makes no call")
        XCTAssertTrue(limiter.allowsServerCall(from: .pull),
                      "second 244: a pull still calls, 61 seconds after the last call")
    }

    func testTheCallLimitAndTheWaitAreTheOwnersNumbers() {
        XCTAssertEqual(RefreshLimiter.buttonCallsPerWindow, 2)
        XCTAssertEqual(RefreshLimiter.buttonWindowSeconds, 3_600)
        XCTAssertEqual(RefreshLimiter.waitAfterACallSeconds, 60)
    }
}
