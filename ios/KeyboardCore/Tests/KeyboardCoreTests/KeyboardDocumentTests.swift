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
        let first = TypedToken.recording("B", before: snapshot(before: ""), revision: 2, previous: nil)!
        let second = TypedToken.recording("r", before: snapshot(before: "B"), revision: 3, previous: first)!
        let third = TypedToken.recording("B", before: snapshot(before: "Br"), revision: 4, previous: second)!
        #expect(third.literal == "BrB")
        #expect(third.matches(snapshot(before: "BrB"), beforeCursor: "BrB"))
        #expect(!third.matches(snapshot(id: UUID(), before: "BrB"), beforeCursor: "BrB"))
        #expect(!third.matches(snapshot(before: "BrB", selected: true), beforeCursor: "BrB"))
        #expect(!third.matches(snapshot(before: "BrB"), beforeCursor: "Br"))
        #expect(TypedToken.recording("B", before: snapshot(before: "Br"), revision: 3, previous: nil) == nil)
        #expect(TypedToken.recording("B", before: snapshot(id: UUID(), before: "Br"), revision: 3, previous: second) == nil)
        #expect(TypedToken.recording(" ", before: snapshot(before: "Br"), revision: 3, previous: second) == nil)
    }

    @Test func callbacksCanLagButNeverAuthorizeAPrematureReplacement() throws {
        let start = snapshot(before: "")
        let token = try #require(TypedToken.recording("a", before: start, revision: 2, previous: nil, now: 1))
        let lag = snapshot(revision: 4, before: "")
        #expect(token.isCurrentOrPending(lag, now: 1.05))
        #expect(!token.matches(lag, beforeCursor: ""))
        #expect(!token.isCurrentOrPending(lag, now: 1.2))
        #expect(!token.isCurrentOrPending(snapshot(revision: 5, before: ""), now: 1.05))
        #expect(!token.isCurrentOrPending(snapshot(id: UUID(), revision: 2, before: ""), now: 1.05))
        let complete = snapshot(revision: 5, before: "a")
        #expect(token.matches(complete, beforeCursor: "a"))
        let next = try #require(TypedToken.recording("b", before: complete, revision: 6, previous: token))
        let end = snapshot(revision: 7, before: "ab")
        #expect(next.removingLast(at: end, result: complete)?.literal == "a")
        #expect(next.removingLast(at: end, result: snapshot(before: "x")) == nil)
        #expect(next.removingLast(at: end, result: snapshot(id: UUID(), before: "a")) == nil)
    }

    @Test func correctionsRequireTheSameFieldCursorAndSelection() {
        let original = snapshot()
        #expect(original.matches(snapshot()))
        #expect(!original.matches(snapshot(id: UUID())))
        #expect(!original.matches(snapshot(before: "please")))
        #expect(!original.matches(snapshot(after: "!")))
        #expect(!original.matches(snapshot(selected: true)))
    }

    @Test func twoPendingTapsKeepTheOriginalDeadlineAndRequireLiveTextForEdits() throws {
        let start = snapshot(before: "")
        let first = try #require(TypedToken.recording("a", before: start, revision: 2, previous: nil, now: 1))
        let second = try #require(TypedToken.recording("b", before: snapshot(revision: 2, before: ""), revision: 3, previous: first, now: 1.08))
        let lag = snapshot(revision: 3, before: "")
        let intermediate = snapshot(revision: 3, before: "a")
        #expect(second.isCurrentOrPending(lag, now: 1.11))
        #expect(second.isCurrentOrPending(intermediate, now: 1.11))
        #expect(!second.matches(lag, beforeCursor: ""))
        #expect(!second.matches(intermediate, beforeCursor: "a"))
        #expect(second.matches(snapshot(revision: 4, before: "ab"), beforeCursor: "ab"))
        #expect(!second.isCurrentOrPending(lag, now: 1.13))
        #expect(!second.isCurrentOrPending(snapshot(revision: 6, before: ""), now: 1.11))
        #expect(!second.isCurrentOrPending(snapshot(id: UUID(), revision: 3, before: ""), now: 1.11))
        #expect(!second.isCurrentOrPending(snapshot(revision: 3, before: "", selected: true), now: 1.11))
        #expect(TypedToken.recording("c", before: lag, revision: 4, previous: second, now: 1.11) == nil)
        let third = try #require(TypedToken.recording("c", before: intermediate, revision: 4, previous: second, now: 1.11))
        #expect(!third.isCurrentOrPending(intermediate, now: 1.13))
    }

    @Test func initialShiftBelongsToTheTappedWord() throws {
        for automatic in [true, false] {
            let first = try #require(TypedToken.recording("W", before: snapshot(before: ""), revision: 2,
                                                           previous: nil, automaticShift: automatic))
            let second = try #require(TypedToken.recording("r", before: first.document, revision: 3,
                                                            previous: first))
            #expect(second.automaticInitial == automatic)
            #expect(second.removingLast(at: second.document, result: first.document)?.automaticInitial == automatic)
            let newWord = try #require(TypedToken.recording("A", before: snapshot(before: "Hi "), revision: 4,
                                                            previous: second))
            #expect(!newWord.automaticInitial)
        }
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
