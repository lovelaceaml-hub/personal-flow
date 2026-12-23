import Foundation
import Testing
@testable import KeyboardCore

struct SwipeResultTests {
    private let field = UUID()

    private func document(
        revision: Int = 1,
        before: String? = "Hi",
        after: String? = " ",
        selected: Bool = false,
        id: UUID? = nil
    ) -> KeyboardDocument {
        KeyboardDocument(id: id ?? field, revision: revision, before: before, after: after,
                         hasSelection: selected)
    }

    private func inserted(_ word: String, in original: KeyboardDocument,
                          revision: Int) -> SwipeResult {
        var result = SwipeResult(document: original, choices: [word, "alternate"])
        let edit = result.select(word, at: original, beforeCursor: original.before)
        #expect(edit != nil)
        result.didInsert(revision: revision)
        return result
    }

    @Test func latestCorrectionUsesExactSuffixAndPreservesSpacingAndCase() {
        let original = document(before: "We", after: " ")
        var result = inserted("hello", in: original, revision: 2)
        let current = document(revision: 2, before: "We hello", after: " ")

        let edit = result.select("alternate", at: current, beforeCursor: current.before)
        #expect(edit?.remove == " hello")
        #expect(edit?.insert == " alternate")
        #expect(edit?.replacing == "hello")
    }

    @Test func correctionCanSwitchToOlderSwipeWithoutDroppingNewerWord() {
        let firstOriginal = document(before: "We", after: " ")
        let older = inserted("hello", in: firstOriginal, revision: 2)
        let afterFirst = document(revision: 2, before: "We hello", after: " ")
        var latest = SwipeResult(document: afterFirst, choices: ["world", "word"],
                                 preceding: older, beforeCursor: afterFirst.before)
        let latestEdit = latest.select("world", at: afterFirst, beforeCursor: afterFirst.before)
        #expect(latestEdit?.insert == " world")
        latest.didInsert(revision: 3)

        let afterBoth = document(revision: 3, before: "We hello world", after: " ")
        latest.switchWord()
        #expect(latest.choices == ["alternate"])
        let olderEdit = latest.select("alternate", at: afterBoth, beforeCursor: afterBoth.before)
        #expect(olderEdit?.remove == " hello world")
        #expect(olderEdit?.insert == " alternate world")
        #expect(olderEdit?.replacing == "hello")
        #expect(!latest.reviewingPrevious)
    }

    @Test func olderCorrectionRejectsStaleDocumentSelectionAndInexactRepeatedSuffix() {
        let firstOriginal = document(before: "We", after: " ")
        let older = inserted("hello", in: firstOriginal, revision: 2)
        let afterFirst = document(revision: 2, before: "We hello", after: " ")
        var latest = SwipeResult(document: afterFirst, choices: ["world", "word"],
                                 preceding: older, beforeCursor: afterFirst.before)
        _ = latest.select("world", at: afterFirst, beforeCursor: afterFirst.before)
        latest.didInsert(revision: 3)

        latest.switchWord()
        #expect(latest.select("alternate", at: document(revision: 3, before: "We hello world",
                                                         selected: true),
                              beforeCursor: "We hello world") == nil)
        #expect(latest.select("alternate", at: document(revision: 3, before: "x hello world"),
                              beforeCursor: "x hello world") == nil)
        #expect(latest.select("alternate", at: document(revision: 3, before: "We hello world"),
                              beforeCursor: "We hello worldx") == nil)
    }

    @Test func identicalOlderAndNewerWordsRemainDistinctSuffixTokens() {
        let firstOriginal = document(before: "We", after: " ")
        let older = inserted("hello", in: firstOriginal, revision: 2)
        let afterFirst = document(revision: 2, before: "We hello", after: " ")
        var latest = SwipeResult(document: afterFirst, choices: ["hello", "world"],
                                 preceding: older, beforeCursor: afterFirst.before)
        _ = latest.select("hello", at: afterFirst, beforeCursor: afterFirst.before)
        latest.didInsert(revision: 3)
        latest.switchWord()

        let edit = latest.select("alternate", at: document(revision: 3, before: "We hello hello"),
                                 beforeCursor: "We hello hello")
        #expect(edit?.remove == " hello hello")
        #expect(edit?.insert == " alternate hello")
    }

    @Test func dismissedOrUnselectedManualResultsCannotEditText() {
        let original = document()
        var manual = SwipeResult(document: original, choices: ["hello", "help"])
        #expect(manual.insertion.isEmpty)
        #expect(manual.select("hello", at: original, beforeCursor: original.before)?.remove == "")

        var dismissed = SwipeResult(document: original, choices: ["hello", "help"])
        dismissed.dismissChoices()
        #expect(!dismissed.showsChoices)
        #expect(dismissed.select("hello", at: original, beforeCursor: original.before) == nil)
    }

    @Test func historyFollowsTheTextNotTheRevision() {
        let firstOriginal = document(before: "We", after: " ")
        let older = inserted("hello", in: firstOriginal, revision: 2)

        let echoed = document(revision: 4, before: "We hello", after: " ")
        let withHistory = SwipeResult(document: echoed, choices: ["world"],
                                      preceding: older, beforeCursor: echoed.before)
        #expect(withHistory.previousWord == "hello")

        let edited = document(revision: 3, before: "We help", after: " ")
        let withoutStaleHistory = SwipeResult(document: edited, choices: ["world"],
                                              preceding: older, beforeCursor: edited.before)
        #expect(withoutStaleHistory.previousWord == nil)

        let differentField = document(revision: 2, before: "We hello", after: " ", id: UUID())
        let withoutForeignHistory = SwipeResult(document: differentField, choices: ["world"],
                                                preceding: older, beforeCursor: differentField.before)
        #expect(withoutForeignHistory.previousWord == nil)
    }

    @Test func everyCallbackWithTheSameTextKeepsAlternatives() {
        let start = document(before: "We")
        var result = inserted("hello", in: start, revision: 2)
        let confirmation = document(revision: 3, before: "We hello")
        let lagging = document(revision: 2, before: "We")
        #expect(result.waitingForInsertion(result.document, at: lagging))
        #expect(!result.waitingForInsertion(result.document, at: document(revision: 2, before: "You")))
        #expect(!result.waitingForInsertion(result.document, at: result.document))
        #expect(result.waitingForInsertion(result.document, at: document(revision: 3, before: "We")))
        let changed = result.acknowledge(at: document(revision: 3, before: "My hello"))
        let selected = result.acknowledge(at: document(revision: 3, before: "We hello", selected: true))
        let elsewhere = result.acknowledge(at: document(revision: 3, before: "We hello", id: UUID()))
        #expect(!changed && !selected && !elsewhere)
        let text = result.acknowledge(at: confirmation)
        let selection = result.acknowledge(at: document(revision: 4, before: "We hello"))
        #expect(text && selection)
        #expect(result.document.revision == 4)
        #expect(!result.waitingForInsertion(result.document, at: lagging))
        #expect(result.expectsSpace)
        #expect(result.select("alternate", at: confirmation, beforeCursor: confirmation.before)?.insert == " alternate")
    }

    @Test func consecutiveSwipesKeepOnlyTheImmediatePredecessor() {
        let firstOriginal = document(before: "We", after: " ")
        let first = inserted("hello", in: firstOriginal, revision: 2)
        let secondStart = document(revision: 2, before: "We hello", after: " ")
        var second = SwipeResult(document: secondStart, choices: ["world", "word"],
                                 preceding: first, beforeCursor: secondStart.before)
        _ = second.select("world", at: secondStart, beforeCursor: secondStart.before)
        second.didInsert(revision: 3)

        let thirdStart = document(revision: 3, before: "We hello world", after: " ")
        let third = SwipeResult(document: thirdStart, choices: ["again", "against"],
                                preceding: second, beforeCursor: thirdStart.before)
        #expect(third.previousWord == "world")
        #expect(third.previousWord != "hello")
    }
}
