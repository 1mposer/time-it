import XCTest
@testable import TimeIt

/// The rename rules behind the Activity page's Name alert.
final class ActivityRenameTests: XCTestCase {

    func testTheNameLimitIsForty() {
        XCTAssertEqual(ActivityRename.maxLength, 40)
    }

    func testAShortNameIsLeftAlone() {
        XCTAssertEqual(ActivityRename.limitedToMaxLength("Padel"), "Padel")
    }

    func testANameOfExactlyFortyCharactersIsLeftAlone() {
        let forty = String(repeating: "a", count: 40)
        XCTAssertEqual(ActivityRename.limitedToMaxLength(forty), forty)
    }

    func testAFortyFirstCharacterIsNotAccepted() {
        let tooLong = String(repeating: "a", count: 41)
        XCTAssertEqual(ActivityRename.limitedToMaxLength(tooLong).count, 40)
    }

    func testAPastedLongNameIsCutAtFortyWithoutSplittingACharacter() {
        let pasted = String(repeating: "👨‍👩‍👧", count: 50)
        let limited = ActivityRename.limitedToMaxLength(pasted)
        XCTAssertEqual(limited.count, 40)
        XCTAssertEqual(limited, String(repeating: "👨‍👩‍👧", count: 40))
    }

    func testSaveIsRefusedForAnEmptyOrBlankName() {
        XCTAssertFalse(ActivityRename.canSave(rawName: ""))
        XCTAssertFalse(ActivityRename.canSave(rawName: "   "))
        XCTAssertFalse(ActivityRename.canSave(rawName: " \n\t "))
    }

    func testSaveIsAllowedForARealName() {
        XCTAssertTrue(ActivityRename.canSave(rawName: "Run"))
        XCTAssertTrue(ActivityRename.canSave(rawName: "  r  "))
    }

    func testTheSavedNameIsTrimmedAndStartsWithACapital() {
        XCTAssertEqual(ActivityRename.savedName(rawName: "  morning run  "), "Morning run")
        XCTAssertEqual(ActivityRename.savedName(rawName: "Already Fine"), "Already Fine")
    }

    func testTheSavedNameFollowsTheEditorsOwnRule() {
        for raw in ["  sunset ride", "élan", "x", "  "] {
            XCTAssertEqual(ActivityRename.savedName(rawName: raw), ActivityDraft.finalLabel(raw))
        }
    }
}
