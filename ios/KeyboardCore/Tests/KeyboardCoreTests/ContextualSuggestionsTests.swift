import Testing
@testable import KeyboardCore

@Suite("Contextual suggestion sources")
struct ContextualSuggestionsTests {
    @Test func phraseCountsNormalizeApostrophesAndWhitespace() {
        #expect(SwipeContext.count(" A   baby ") == 14)
        #expect(SwipeContext.count("I’m going") == SwipeContext.count("i'm going"))
        #expect(SwipeContext.count("unobserved synthetic phrase") == 0)
    }

    @Test func repairsComeBeforeSystemGuessesAndAreLazy() {
        let words = KeyboardPredictions.suggestionWords(
            for: "teh", before: "teh", capitalized: false, vocabulary: [], corrections: [],
            correctionsForPrefix: { ["the", "THE"] },
            guesses: { ["teh", "ten"] }, completions: { [] })
        #expect(words == ["the", "ten"])
        let one = KeyboardPredictions.suggestionWords(
            for: "y", before: "thank y", capitalized: false, vocabulary: [], corrections: [],
            correctionsForPrefix: { Issue.record("Unexpected repair lookup"); return [] },
            guesses: { Issue.record("Unexpected system lookup"); return [] }, completions: { [] })
        #expect(one.first == "you")
    }

    @Test func specificLibraryPrefixSurvivesMultipleSpellingGuesses() {
        let words = KeyboardPredictions.suggestionWords(
            for: "alde", before: "alde", capitalized: false, vocabulary: ["Alderwick"], corrections: [],
            protected: ["alderwick"], correctionsForPrefix: { ["lade", "alee"] },
            guesses: { Issue.record("Both positions already filled"); return [] }, completions: { [] })
        #expect(words == ["Alderwick", "lade"])
    }

    @Test func normalizedDuplicatesAndTypedWordAreRemoved() {
        let words = KeyboardPredictions.suggestionWords(
            for: "don", before: "don", capitalized: false, vocabulary: [], corrections: [],
            guesses: { ["DON", "don't", "don’t", "Donor"] }, completions: { [] })
        #expect(words == ["don't", "Donor"])
    }
}
