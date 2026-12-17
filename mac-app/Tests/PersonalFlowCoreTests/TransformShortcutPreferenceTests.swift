import XCTest
@testable import PersonalFlowCore

final class TransformShortcutPreferenceTests: XCTestCase {
    func testChoicesAreDistinctAndDisabledDoesNotRegister() {
        XCTAssertNil(TransformShortcutPreference.disabled.keyCode)
        let keys = TransformShortcutPreference.allCases.compactMap(\.keyCode)
        XCTAssertEqual(Set(keys).count, keys.count)
        XCTAssertEqual(TransformShortcutPreference(rawValue: "unknown") ?? .disabled, .disabled)
    }
}
