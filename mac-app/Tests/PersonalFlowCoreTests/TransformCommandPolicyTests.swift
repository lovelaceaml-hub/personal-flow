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
}
