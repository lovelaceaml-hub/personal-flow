import Foundation
import Testing
@testable import KeyboardCore

struct KeyboardDocumentTests {
    private let field = UUID()

    private func snapshot(
        id: UUID? = nil, revision: Int = 1, before: String? = "please sen",
        after: String? = ".", selected: Bool = false
    ) -> KeyboardDocument {
        KeyboardDocument(id: id ?? field, revision: revision, before: before, after: after,
                         hasSelection: selected)
    }

    @Test func quickTextRequiresContinuousPhysicalTapsAtSameCursor() {
        let first = QuickTextToken.recording("B", before: snapshot(before: ""), revision: 2, previous: nil)!
        let second = QuickTextToken.recording("r", before: snapshot(before: "B"), revision: 3, previous: first)!
        let third = QuickTextToken.recording("B", before: snapshot(before: "Br"), revision: 4, previous: second)!
        #expect(third.literal == "BrB")
        #expect(third.matches(snapshot(before: "BrB"), beforeCursor: "BrB"))
        #expect(!third.matches(snapshot(id: UUID(), before: "BrB"), beforeCursor: "BrB"))
        #expect(!third.matches(snapshot(before: "BrB", selected: true), beforeCursor: "BrB"))
        #expect(!third.matches(snapshot(before: "BrB"), beforeCursor: "Br"))
        #expect(QuickTextToken.recording("B", before: snapshot(before: "Br"), revision: 3, previous: nil) == nil)
        #expect(QuickTextToken.recording("B", before: snapshot(id: UUID(), before: "Br"), revision: 3, previous: second) == nil)
        #expect(QuickTextToken.recording(" ", before: snapshot(before: "Br"), revision: 3, previous: second) == nil)
    }

    @Test func correctionsRequireTheSameFieldCursorAndSelection() {
        let original = snapshot()
        #expect(original.matches(snapshot()))
        #expect(!original.matches(snapshot(id: UUID())))
        #expect(!original.matches(snapshot(before: "please")))
        #expect(!original.matches(snapshot(after: "!")))
        #expect(!original.matches(snapshot(selected: true)))
    }

    @Test func rewritesRequireExactSelectionAndField() {
        let original = snapshot(selected: true)
        #expect(original.matchesSelection(snapshot(selected: true), expected: "draft", selected: "draft"))
        #expect(!original.matchesSelection(snapshot(selected: true), expected: "draft", selected: "other"))
        #expect(!original.matchesSelection(snapshot(id: UUID(), selected: true), expected: "draft", selected: "draft"))
        #expect(!original.matchesSelection(snapshot(revision: 2, selected: true), expected: "draft", selected: "draft"))
    }

    @Test func replacementUndoRequiresUnchangedCursorAndFullSuffix() {
        let original = snapshot(before: "hello world", after: "")
        #expect(original.matchesReplacement(original, expected: "world", beforeCursor: "hello world"))
        #expect(!original.matchesReplacement(original, expected: "world", beforeCursor: "hello wor"))
        #expect(!original.matchesReplacement(snapshot(revision: 2, before: "hello world", after: ""), expected: "world", beforeCursor: "hello world"))
        #expect(!original.matchesReplacement(original, expected: "", beforeCursor: "hello world"))
    }

    @Test func liveSwipeAcceptsOnlyARefreshOfTheSameInsertionPoint() {
        let original = snapshot()
        #expect(original.sameInsertionPoint(as: snapshot(revision: 2)))
        #expect(!original.sameInsertionPoint(as: snapshot(id: UUID(), revision: 2)))
        #expect(!original.sameInsertionPoint(as: snapshot(revision: 2, before: "please")))
        #expect(!original.sameInsertionPoint(as: snapshot(revision: 2, after: "!")))
        #expect(!original.sameInsertionPoint(as: snapshot(revision: 2, selected: true)))
        #expect(!snapshot(selected: true).sameInsertionPoint(as: snapshot()))
    }

    @Test func deferredEditsRejectMovementToAnIdenticalContext() {
        let original = snapshot()
        #expect(!original.matches(snapshot(revision: 2)))
    }

    @Test func projectedInsertionCanBeCheckedAfterTheHostUpdatesItsContext() {
        let original = snapshot(before: nil, after: nil, selected: true)
        let inserted = String(repeating: "text ", count: 12)
        let projected = original.afterInserting(inserted, revision: 2)
        #expect(projected.matches(snapshot(revision: 2, before: inserted, after: "")))
        #expect(!projected.matches(snapshot(id: UUID(), revision: 2, before: inserted, after: "")))
        #expect(!projected.matches(snapshot(revision: 3, before: inserted, after: "")))
        #expect(!projected.matches(snapshot(revision: 2, before: inserted + "x", after: "")))
    }

    @Test func suggestionsRespectWordBoundariesAndPreserveTrailingText() {
        #expect(TypingBehavior.suggestionWord(before: "please sen", after: ".") == "sen")
        #expect(TypingBehavior.suggestionWord(before: "I can’t", after: nil) == "can’t")
        #expect(TypingBehavior.suggestionWord(before: "please", after: "ment") == nil)
        #expect(TypingBehavior.suggestionWord(before: "done.", after: nil) == nil)
        #expect(TypingBehavior.suggestionWord(before: String(repeating: "a", count: 25), after: nil) == nil)
        #expect(TypingBehavior.suggestionInsertion("send", after: ".") == "send")
        #expect(TypingBehavior.suggestionInsertion("send", after: " now") == "send")
        #expect(TypingBehavior.suggestionInsertion("send", after: "") == "send ")
    }
}
