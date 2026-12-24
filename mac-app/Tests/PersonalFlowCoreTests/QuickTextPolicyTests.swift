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

    /// Typing asks after every word. The database is read once, and again only after a snippet changed.
    func testTypingReadsTheSnippetsOnlyAfterAChange() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = try FlowDatabase(rootDirectory: folder)
        var entries = QuickTextEntries(), reads = 0
        func typed() -> [SnippetEntry] {
            entries.current(version: database.snippetVersion) { reads += 1; return database.listSnippets() }
        }

        // No Quick Text: one read, then nothing to look for in the field either.
        try database.upsertSnippet(SnippetEntry(id: "plain", trigger: "sig", expansion: "Kind regards"))
        for _ in 1...10 { XCTAssertTrue(typed().isEmpty) }
        XCTAssertEqual(reads, 1)

        // A read that failed is not the same as an empty library: the next word reads again.
        var failing = QuickTextEntries()
        XCTAssertTrue(failing.current(version: 1) { throw CocoaError(.fileReadUnknown) }.isEmpty)
        XCTAssertEqual(failing.current(version: 1) { [entry] }, [entry])

        // Added, edited and deleted are each seen at the next word.
        var quick = entry
        try database.upsertSnippet(quick)
        for _ in 1...10 { XCTAssertEqual(Set(typed().map(\.trigger)), ["sig", "brb"]) }
        XCTAssertEqual(reads, 2)
        quick.expansion = "Back soon"
        try database.upsertSnippet(quick)
        XCTAssertEqual(typed().first { $0.id == quick.id }?.expansion, "Back soon")
        quick.deletedAt = Date()
        try database.upsertSnippet(quick)
        XCTAssertTrue(typed().isEmpty)
        XCTAssertEqual(reads, 4)

        // A dictation, a note or another setting is no reason to read them again.
        try database.setSettings(["context_awareness_enabled": "0"])
        XCTAssertTrue(typed().isEmpty)
        XCTAssertEqual(reads, 4)
    }
}
