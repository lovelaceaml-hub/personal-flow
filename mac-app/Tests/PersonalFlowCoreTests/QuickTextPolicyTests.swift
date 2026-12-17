import XCTest
import PersonalFlowContracts
@testable import PersonalFlowCore

final class QuickTextPolicyTests: XCTestCase {
    private let entry = SnippetEntry(trigger: "brb", expansion: "Be right back", quickText: true)

    func testBoundaryAndUTF16Range() {
        let value = "🙂 brb "
        let match = QuickTextPolicy.match(value: value, selection: NSRange(location: (value as NSString).length, length: 0), snippets: [entry])
        XCTAssertEqual(match?.range, NSRange(location: 3, length: 4))
        XCTAssertEqual(match?.replacement, "Be right back ")
        XCTAssertNil(QuickTextPolicy.match(value: value, selection: NSRange(location: 3, length: 4), snippets: [entry]))
    }

    func testUnsafeContextsAndNonMatches() {
        for value in ["user@brb ", "https://brb ", "let x = brb ", "`brb ", "xbrb ", "brb"] {
            XCTAssertNil(QuickTextPolicy.match(value: value, selection: NSRange(location: (value as NSString).length, length: 0), snippets: [entry]), value)
        }
        XCTAssertFalse(QuickTextPolicy.permitsApplication("com.apple.Terminal"))
        XCTAssertFalse(QuickTextPolicy.permitsApplication("com.microsoft.VSCode"))
        XCTAssertTrue(QuickTextPolicy.permitsApplication("com.apple.TextEdit"))
    }

    func testPunctuationAndAmbiguity() {
        let value = "brb!"
        let selection = NSRange(location: 4, length: 0)
        XCTAssertEqual(QuickTextPolicy.match(value: value, selection: selection, snippets: [entry])?.replacement, "Be right back!")
        XCTAssertNil(QuickTextPolicy.match(value: value, selection: selection, snippets: [entry, entry]))
    }
}
