import Foundation
import Testing
@testable import KeyboardCore

struct SwipeContextTests {
    typealias Candidate = SwipeDecoder.Candidate
    let close = [Candidate(word: "god", score: 0.12), Candidate(word: "good", score: 0.20)]

    @Test func contextOnEitherSideAndCommonTrigramsResolveClosePaths() {
        #expect(SwipeContext.ranked(close, before: "", after: " morning").first?.word == "good")
        #expect(SwipeContext.ranked(close, before: "Sounds ", after: "").first?.word == "good")
        #expect(SwipeContext.ranked(close, before: "Sounds ", after: "", protected: ["god"]).first?.word == "god")
        #expect(SwipeContext.ranked(close, before: "", after: "").first?.word == "god")
        #expect(SwipeContext.score(["going", "to"], "be") > 0.2)
        #expect(SwipeContext.score(["going", "to"], "zzzz") == 0)
    }

    @Test func contextDoesNotRewriteUnrelatedUncertainOrProtectedChoices() {
        func resolve(_ candidates: [Candidate], _ next: String = "morning", protected: Set<String> = []) -> String? {
            SwipeContext.previousChoice(candidates, before: "", next: next, protected: protected)
        }
        #expect(resolve(close) == "good")
        #expect(resolve(close, "bless") == nil)
        #expect(resolve([close[0], .init(word: "good", score: 0.2, usedWordBoost: true)]) == nil)
        #expect(resolve(close, protected: ["god"]) == nil)
        #expect(resolve([close[0], .init(word: "good", score: 1.4)]) == nil)
        #expect(resolve([.init(word: "god", score: 0, usedRecovery: true), close[1]]) == nil)
        #expect(resolve([.init(word: "help", score: 0), .init(word: "hello", score: 0.2)], "world") == "hello")
    }

    @Test func lookBackUsesOneExactSuffixAndUndoKeepsTheNewWord() throws {
        let field = KeyboardDocument(id: UUID(), revision: 2, before: "Hi. ", after: nil, hasSelection: false)
        var prior = SwipeResult(document: field, choices: ["God", "Good"])
        let insertion0 = prior.select("God", at: field, beforeCursor: field.before)
        #expect(insertion0 != nil)
        prior.allowContextReview(close)
        prior.didInsert(revision: 3)
        let live = prior.document
        var next = SwipeResult(document: live, choices: ["morning", "mourning"],
                               preceding: prior, beforeCursor: live.before)
        let insertion1 = next.select("morning", at: live, beforeCursor: live.before)
        #expect(insertion1 != nil)
        let accepted1 = next.contextualEdit(at: live, beforeCursor: "Hi. Bad", protected: []) == nil
        #expect(accepted1)
        let correction = next.contextualEdit(at: live, beforeCursor: live.before, protected: [])
        let change = try #require(correction)
        #expect(change.edit.remove == "God")
        #expect(change.edit.insert == "Good morning")
        #expect(change.undo.restore == "God morning")
        #expect(change.undo.remove == "Good morning")
        next.didInsert(revision: 7)
        #expect(next.document.before == "Hi. Good morning")
        #expect(next.choices == ["mourning"])
        #expect(change.undo.previous?.previousWord == "God")
        #expect(change.undo.previous?.choices == ["mourning"])
        prior.lockChoices()
        var locked = SwipeResult(document: live, choices: ["morning"], preceding: prior, beforeCursor: live.before)
        let insertion2 = locked.select("morning", at: live, beforeCursor: live.before)
        #expect(insertion2 != nil)
        let accepted2 = locked.contextualEdit(at: live, beforeCursor: live.before, protected: []) == nil
        #expect(accepted2)
    }
}
