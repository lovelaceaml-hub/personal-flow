import Foundation
import PersonalFlowContracts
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

    @Test func aStyleAfterCleanUpStartsFromThePersonsWordsAndUndoIsOneStep() throws {
        let typed = "see  you at 7:30", clean = "See you at 7:30", styled = "I will see you at 7:30."
        let first = try #require(MessageEdit.capture(document: field(typed), selected: nil, before: typed))
        let cleaned = field(clean, revision: 1)
        let second = try #require(MessageEdit.capture(after: first.undo(for: clean), document: cleaned, selected: nil, before: clean))
        #expect(second.text == clean && second.original == typed)
        #expect(second.matches(cleaned, selected: nil, before: clean))
        let undo = second.undo(for: styled)
        #expect(undo.original == typed && undo.canRestore(field(styled, revision: 2), selected: nil, before: styled))
    }

    @Test func aStyleIsNotOfferedOnceTheCleanedTextChanged() throws {
        let first = try #require(MessageEdit.capture(document: field("Hi ", "!", selected: true), selected: "i  am", before: "Hi "))
        let undo = first.undo(for: "I am")
        let after = try #require(MessageEdit.capture(after: undo, document: field("Hi I am", "!"), selected: nil, before: "Hi I am"))
        #expect(after.text == "I am" && after.original == "i  am")
        #expect(MessageEdit.capture(after: undo, document: field("Hi I am so", "!"), selected: nil, before: "Hi I am so") == nil)
        #expect(MessageEdit.capture(after: undo, document: field("Hi I am", "!", different: true), selected: nil, before: "Hi I am") == nil)
        #expect(MessageEdit.capture(after: undo, document: field("", "!", selected: true), selected: "Hi", before: "") == nil)
        let selected = try #require(MessageEdit.capture(after: undo, document: field("Hi ", "!", selected: true), selected: "I am", before: "Hi "))
        #expect(selected.scope == .selection && selected.original == "i  am")
    }

    @Test func theStyleUsedLastLeadsTheRowAndTheOthersKeepTheirOrder() {
        let styles = ["work", "personal", "email"].map { ToneProfile(id: $0, name: $0, instructions: "", freedom: .light) }
        #expect(StyleRow.order(styles, last: "email").map(\.id) == ["email", "work", "personal"])
        // None yet, or one that was deleted or hidden.
        #expect(StyleRow.order(styles, last: "").map(\.id) == ["work", "personal", "email"])
        #expect(StyleRow.order(styles, last: "gone").map(\.id) == ["work", "personal", "email"])
    }

    @Test func aDoubleTapOnTheWandDoesNotReachAStyle() {
        #expect(!StyleRow.takesTaps(shownAt: 10, now: 10))
        #expect(!StyleRow.takesTaps(shownAt: 10, now: 10.5))
        #expect(StyleRow.takesTaps(shownAt: 10, now: 10.75))
    }
}
