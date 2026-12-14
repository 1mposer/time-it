import XCTest
@testable import TimeIt

/// The full-list words the owner approved: the add slot's at-cap label (also
/// the limit alert's title) and the alert's message line. The UI test
/// `testAtTheSoftCapTheAddSlotRaisesTheLimitAlert` shows both on screen.
final class ActivityCapCopyTests: XCTestCase {

    func testTheLimitSentenceNamesTheCapOfTen() {
        XCTAssertEqual(ActivityStore.softCap, 10)
        // Deliberate value pin: owner ruling 21
        XCTAssertEqual(ActivityCapCopy.limitSentence, "You can have up to 10 Activities.")
    }

    func testTheAlertMessageSaysWhatToDo() {
        // Deliberate value pin: owner ruling 49
        XCTAssertEqual(ActivityCapCopy.alertMessage, "Delete one to add another.")
    }

    /// The words inside the main screen's add capsule below the cap (and the
    /// first-launch capsule). The UI test
    /// `testGhostAddCardIsVisibleAfterCardsAndOpensTheWizard` shows them on screen.
    func testTheAddControlSaysAddActivity() {
        // Deliberate value pin: owner ruling 59
        XCTAssertEqual(AddActivityCopy.buttonTitle, "Add Activity")
    }
}
