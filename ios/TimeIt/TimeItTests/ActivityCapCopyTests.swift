import XCTest
@testable import TimeIt

/// The full-list words: the add slot's label and the alert shown when an add
/// is refused at the cap. The alert itself cannot be raised from one iPhone
/// screen (the add slot is disabled at the cap), so its words are pinned here.
final class ActivityCapCopyTests: XCTestCase {

    func testTheLimitSentenceNamesTheCapOfTen() {
        XCTAssertEqual(ActivityStore.softCap, 10)
        XCTAssertEqual(ActivityCapCopy.limitSentence, "You can have up to 10 Activities.")
    }

    func testTheAlertMessageSaysWhatToDo() {
        XCTAssertEqual(ActivityCapCopy.alertMessage, "Delete one to add another.")
    }

    func testTheAlertHasOneOKButton() {
        XCTAssertEqual(ActivityCapCopy.alertButton, "OK")
    }
}
