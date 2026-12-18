import Foundation
import Testing
@testable import KeyboardCore

struct SwipePredictionBoundaryTests {
    @Test func disabledPredictionsDoNotUseLearnedCorrections() {
        let correction = SwipeLearning.Record(intended: "there", mistaken: "their", count: 5)
        #expect(KeyboardPredictions.nextWords(before: "hello ", capitalized: false, locked: false,
                                              corrections: [correction], phrases: true, enabled: false).isEmpty)
    }

    @Test func predictionDoesNotReplaceAWordAcrossTheCursor() {
        #expect(KeyboardPredictions.prefix(before: "hel", after: "lo ") == nil)
        #expect(KeyboardPredictions.prefix(before: " h", after: "ello") == nil)
        #expect(KeyboardPredictions.prefix(before: " h", after: " ") == "h")
    }

    @Test func contextualLookbackRefusesAddressAndPathContexts() {
        let candidates: [SwipeDecoder.Candidate] = [
            .init(word: "god", score: 0.12), .init(word: "good", score: 0.20)
        ]
        #expect(SwipeContext.previousChoice(candidates, before: "", next: "morning", protected: []) == "good")
        #expect(SwipeContext.previousChoice(candidates, before: "user@host ", next: "morning", protected: []) == nil)
        #expect(SwipeContext.previousChoice(candidates, before: "/tmp/ ", next: "morning", protected: []) == nil)
    }

    @Test func lookbackCannotChangeProtectedAlternative() {
        let candidates: [SwipeDecoder.Candidate] = [
            .init(word: "god", score: 0.12), .init(word: "good", score: 0.20)
        ]
        #expect(SwipeContext.previousChoice(candidates, before: "", next: "morning", protected: ["good"]) == nil)
    }

    @Test func manuallyLockedSwipeCannotBeReconsidered() {
        let doc = KeyboardDocument(id: UUID(), revision: 1, before: "", after: "", hasSelection: false)
        var prior = SwipeResult(document: doc, choices: ["god", "good"])
        _ = prior.select("god", at: doc, beforeCursor: "")
        prior.allowContextReview([.init(word: "god", score: 0.12), .init(word: "good", score: 0.20)])
        prior.lockChoices()
        prior.didInsert(revision: 1)
        let current = prior.document
        var next = SwipeResult(document: current, choices: ["morning"], preceding: prior,
                               beforeCursor: current.before)
        _ = next.select("morning", at: current, beforeCursor: current.before)
        #expect(next.contextualEdit(at: current, beforeCursor: current.before, protected: []) == nil)
    }
}
