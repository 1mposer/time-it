import XCTest
@testable import TimeIt

/// The rule that turns the open floating "+"'s small discs to glass: only
/// once the newest opening has ended, never from a late completion of an
/// older open or close.
final class FloatingPlusRestTrackerTests: XCTestCase {

    func testAClosedButtonIsNotAtRest() {
        let tracker = FloatingPlusRestTracker()
        XCTAssertFalse(tracker.isAtRestOpen)
    }

    func testTheEndOfAnOpeningSetsAtRest() {
        var tracker = FloatingPlusRestTracker()
        let opening = tracker.motionStarted()
        XCTAssertFalse(tracker.isAtRestOpen, "solid while the opening runs")
        tracker.motionEnded(motionNumber: opening, isOpenNow: true)
        XCTAssertTrue(tracker.isAtRestOpen, "glass once the opening has ended")
    }

    func testStartingACloseClearsAtRestAtOnce() {
        var tracker = FloatingPlusRestTracker()
        let opening = tracker.motionStarted()
        tracker.motionEnded(motionNumber: opening, isOpenNow: true)

        _ = tracker.motionStarted()
        XCTAssertFalse(tracker.isAtRestOpen, "solid again before the discs start to shrink")
    }

    func testTheEndOfAClosingLeavesItNotAtRest() {
        var tracker = FloatingPlusRestTracker()
        let opening = tracker.motionStarted()
        tracker.motionEnded(motionNumber: opening, isOpenNow: true)
        let closing = tracker.motionStarted()
        tracker.motionEnded(motionNumber: closing, isOpenNow: false)
        XCTAssertFalse(tracker.isAtRestOpen)
    }

    /// The fault seen on the slow recording: close, then open again before
    /// the close has ended. The old close's completion arrives while the new
    /// opening still runs and must not turn the discs to glass.
    func testALateCompletionOfAnOlderCloseDuringANewOpeningIsIgnored() {
        var tracker = FloatingPlusRestTracker()
        let firstOpening = tracker.motionStarted()
        tracker.motionEnded(motionNumber: firstOpening, isOpenNow: true)
        let closing = tracker.motionStarted()
        _ = tracker.motionStarted()

        // The button is open again at this moment, so a naive rule would
        // read "open" and set at rest too early.
        tracker.motionEnded(motionNumber: closing, isOpenNow: true)
        XCTAssertFalse(tracker.isAtRestOpen, "an older motion never sets at rest")
    }

    func testALateCompletionOfAnOlderOpeningDuringANewOpeningIsIgnored() {
        var tracker = FloatingPlusRestTracker()
        let firstOpening = tracker.motionStarted()
        _ = tracker.motionStarted()   // closed before the opening ended
        let secondOpening = tracker.motionStarted()

        tracker.motionEnded(motionNumber: firstOpening, isOpenNow: true)
        XCTAssertFalse(tracker.isAtRestOpen, "the first opening's completion is too old")
        tracker.motionEnded(motionNumber: secondOpening, isOpenNow: true)
        XCTAssertTrue(tracker.isAtRestOpen, "the newest opening's completion counts")
    }

    func testALateCompletionAfterTheNewestOneDoesNotUndoIt() {
        var tracker = FloatingPlusRestTracker()
        let opening = tracker.motionStarted()
        _ = tracker.motionStarted()
        let reopening = tracker.motionStarted()
        tracker.motionEnded(motionNumber: reopening, isOpenNow: true)

        tracker.motionEnded(motionNumber: opening, isOpenNow: false)
        XCTAssertTrue(tracker.isAtRestOpen, "an older completion never clears at rest either")
    }

    /// Leaving the screen closes the button without a motion: the newest
    /// opening's completion then finds it closed.
    func testACompletionThatFindsTheButtonClosedLeavesItNotAtRest() {
        var tracker = FloatingPlusRestTracker()
        let opening = tracker.motionStarted()
        tracker.motionEnded(motionNumber: opening, isOpenNow: false)
        XCTAssertFalse(tracker.isAtRestOpen)
    }
}
