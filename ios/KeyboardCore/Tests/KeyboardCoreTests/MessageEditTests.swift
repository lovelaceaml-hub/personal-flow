import Foundation
import Testing
@testable import KeyboardCore

struct MessageEditTests {
    let id = UUID()
    func field(_ before: String, _ after: String = "", selected: Bool = false, revision: Int = 0,
               different: Bool = false) -> KeyboardDocument {
        .init(id: different ? UUID() : id, revision: revision,
              before: before, after: after, hasSelection: selected)
    }

    @Test func identicalSelectionSurvivesCallbacksButNotEditsOrAFieldChange() throws {
        let s = try #require(MessageEdit.capture(document: field("Hi ", "!", selected: true),
                                                 selected: "I  am", before: "Hi "))
        #expect(s.matches(field("Hi ", "!", selected: true, revision: 3), selected: "I  am", before: "Hi "))
        #expect(!s.matches(field("Hi ", "!", selected: true), selected: "I am", before: "Hi "))
        #expect(!s.matches(field("Hi ", "?", selected: true), selected: "I  am", before: "Hi "))
        #expect(!s.matches(field("Hi ", "!", selected: true, different: true), selected: "I  am", before: "Hi "))
        #expect(!s.matches(field("Hi ", "!"), selected: nil, before: "Hi "))
        let undo = s.undo(for: "I am")
        #expect(undo.canRestore(field("Hi I am", "!", revision: 8), selected: nil, before: "Hi I am"))
        #expect(!undo.canRestore(field("Hi I am", "?"), selected: nil, before: "Hi I am"))
    }

    @Test func draftAndLastDictationRequireExactSuffix() throws {
        let before = "Existing content. One  two"
        let doc = field(before)
        let source = try #require(MessageEdit.capture(document: doc, selected: nil, before: before,
            lastDictation: ("One  two", doc)))
        #expect(source.scope == .dictation)
        #expect(!source.matches(doc, selected: nil, before: "One"))
        #expect(source.undo(for: "One two").canRestore(field("Existing content. One two"),
                    selected: nil, before: "Existing content. One two"))
        #expect(MessageEdit.capture(document: doc, selected: nil, before: "two", lastDictation: ("One  two", doc)) == nil)
        #expect(MessageEdit.capture(document: field("abc", "after"), selected: nil, before: "abc") == nil)
        #expect(MessageEdit.capture(document: field(""), selected: nil, before: "") == nil)
        #expect(MessageEdit.capture(document: field("a", selected: true), selected: nil, before: "a") == nil)
        let short = try #require(MessageEdit.capture(document: field("word"), selected: nil, before: "word"))
        #expect(!short.requiresPreview(for: "Word"))
    }

    @Test func longEditsPreviewAndUndoRequiresVerifiedSelection() throws {
        let long = String(repeating: "Hello  world. ", count: 20)
        let source = try #require(MessageEdit.capture(document: field("", selected: true), selected: long, before: ""))
        #expect(source.requiresPreview(for: "Example"))
        #expect(!source.needsSelection)
        let suffix = try #require(MessageEdit.capture(document: field(long), selected: nil, before: long))
        #expect(suffix.needsSelection)
        let replacement = long + "Done."
        let undo = source.undo(for: replacement)
        #expect(!undo.canRestore(field(replacement), selected: nil, before: replacement))
        #expect(undo.canRestore(field("", selected: true, revision: 2), selected: replacement, before: ""))
        #expect(!undo.canRestore(field("", selected: true, different: true), selected: replacement, before: ""))
        #expect(MessageEdit.capture(document: field("", selected: true),
            selected: String(repeating: "x", count: 12_001), before: "") == nil)
    }
}
