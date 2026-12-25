import XCTest
@testable import PersonalFlowCore

final class TransformCommandPolicyTests: XCTestCase {
    func testOnlyUnchangedFocusedSelectionCanBeApplied() {
        XCTAssertTrue(TransformCommandPolicy.canApply(secureInput: false, sameFocus: true,
                                                     original: "Draft", selected: "Draft"))
        XCTAssertFalse(TransformCommandPolicy.canApply(secureInput: true, sameFocus: true,
                                                      original: "Draft", selected: "Draft"))
        XCTAssertFalse(TransformCommandPolicy.canApply(secureInput: false, sameFocus: false,
                                                      original: "Draft", selected: "Draft"))
        XCTAssertFalse(TransformCommandPolicy.canApply(secureInput: false, sameFocus: true,
                                                      original: "Draft", selected: "Changed"))
        XCTAssertFalse(TransformCommandPolicy.canApply(secureInput: false, sameFocus: true,
                                                      original: "Draft", selected: nil))
        XCTAssertFalse(TransformCommandPolicy.canApply(secureInput: false, sameFocus: true,
                                                      original: "", selected: ""))
    }

    private func opening(byTap: Bool = true, isBusy: Bool = false, secureInput: Bool = false, isPasswordApp: Bool = false,
                         selected: String? = "Draft") -> TransformCommandPolicy.Opening {
        TransformCommandPolicy.opening(byTap: byTap, isBusy: isBusy, secureInput: secureInput, isPasswordApp: isPasswordApp, selected: selected)
    }

    func testATapWithNothingSelectedStaysQuiet() {
        XCTAssertEqual(opening(), .open)
        XCTAssertEqual(opening(selected: nil), .stayQuiet)
        XCTAssertEqual(opening(selected: " \n"), .stayQuiet)
        XCTAssertEqual(opening(byTap: false, selected: nil), .askForSelection)
    }

    func testAPasswordFieldNeverOpensTheList() {
        for byTap in [true, false] {
            XCTAssertNotEqual(opening(byTap: byTap, secureInput: true), .open)
            XCTAssertNotEqual(opening(byTap: byTap, isPasswordApp: true), .open)
        }
    }

    func testARecordingKeepsTheListClosed() {
        XCTAssertEqual(opening(isBusy: true), .stayQuiet)
        XCTAssertEqual(opening(byTap: false, isBusy: true), .stayQuiet)
    }

    func testTheSameWordsElsewhereAreAnotherSelection() {
        XCTAssertTrue(TransformCommandPolicy.isSamePlace(NSRange(location: 3, length: 5), NSRange(location: 3, length: 5)))
        XCTAssertFalse(TransformCommandPolicy.isSamePlace(NSRange(location: 3, length: 5), NSRange(location: 20, length: 5)))
        XCTAssertFalse(TransformCommandPolicy.isSamePlace(NSRange(location: 3, length: 5), nil))
        XCTAssertTrue(TransformCommandPolicy.isSamePlace(nil, NSRange(location: 3, length: 5)))
    }

    func testTextThatCannotBeEditedIsOnlyCopied() {
        XCTAssertFalse(TransformCommandPolicy.isEditable(textCanBeSet: false, valueCanBeSet: false))
        XCTAssertFalse(TransformCommandPolicy.isEditable(textCanBeSet: nil, valueCanBeSet: false))
        XCTAssertTrue(TransformCommandPolicy.isEditable(textCanBeSet: false, valueCanBeSet: true))
        XCTAssertTrue(TransformCommandPolicy.isEditable(textCanBeSet: nil, valueCanBeSet: nil))
    }
}
