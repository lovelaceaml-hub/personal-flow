import Testing
@testable import KeyboardCore

struct PredictionCompetitionTests {
    @Test func repairCompetesWithContextInsteadOfBeingHidden() {
        let words = KeyboardPredictions.suggestionWords(
            for: "mo", before: "good mo", capitalized: false, vocabulary: [],
            corrections: [], correctionsForPrefix: { ["more"] },
            guesses: { ["month"] }, completions: { [] })
        #expect(words.contains("more"))
        #expect(words.contains("morning"))
    }

    @Test func learnedContinuationUsesContiguousContextAndFrequency() {
        var vocabulary = LearnedVocabulary()
        for _ in 0..<3 { _ = vocabulary.observe(["need", "coffee"]) }
        for _ in 0..<5 { _ = vocabulary.observe(["need", "tea"]) }
        for _ in 0..<3 { _ = vocabulary.observe(["really", "need", "coffee"]) }
        let learned = vocabulary.suggestions(before: "really need ", prefix: "", phrases: true)
        #expect(learned.first == "coffee")
        let words = KeyboardPredictions.nextWords(before: "really need ", capitalized: false,
                                                  locked: false, phrases: true, learned: learned)
        #expect(words.first == "coffee")
        #expect(vocabulary.suggestions(before: "unrelated ", prefix: "", phrases: true).isEmpty)
    }

    @Test func learnedDuplicatesDoNotConsumeSlots() {
        let words = KeyboardPredictions.nextWords(before: "thank ", capitalized: false, locked: false,
                                                  phrases: true, learned: ["you", "YOU", "everyone"])
        #expect(words.filter { $0.lowercased() == "you" }.count == 1)
        #expect(words.contains("everyone"))
    }
}
