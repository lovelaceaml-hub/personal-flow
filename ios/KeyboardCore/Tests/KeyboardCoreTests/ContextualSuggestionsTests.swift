import Testing
@testable import KeyboardCore

@Suite("Contextual suggestion sources")
struct ContextualSuggestionsTests {
    @Test func phraseCountsNormalizeApostrophesAndWhitespace() {
        #expect(SwipeContext.count(" A   baby ") == 14)
        #expect(SwipeContext.count("I’m going") == SwipeContext.count("i'm going"))
        #expect(SwipeContext.count("unobserved synthetic phrase") == 0)
    }

    @Test func repairsAreOfferedOnceAndAreLazy() {
        let words = KeyboardPredictions.suggestionWords(
            for: "teh", before: "teh", capitalized: false, index: nil, corrections: [],
            correctionsForPrefix: { ["teh", "the", "THE", "ten"] },
            completions: { [] })
        #expect(words == ["the", "ten"])
        let one = KeyboardPredictions.suggestionWords(
            for: "y", before: "thank y", capitalized: false, index: nil, corrections: [],
            correctionsForPrefix: { Issue.record("Unexpected repair lookup"); return [] },
            completions: { Issue.record("Unexpected system lookup"); return [] })
        #expect(one.first == "you")
    }

    @Test func specificLibraryPrefixSurvivesMultipleSpellingGuesses() {
        let words = KeyboardPredictions.suggestionWords(
            for: "alde", before: "alde", capitalized: false, index: .init(["Alderwick"]), corrections: [],
            protected: ["alderwick"], correctionsForPrefix: { ["lade", "alee"] },
            completions: { Issue.record("Both positions already filled"); return [] })
        #expect(words == ["Alderwick", "lade"])
    }

    @Test func normalizedDuplicatesAndTypedWordAreRemoved() {
        let words = KeyboardPredictions.suggestionWords(
            for: "don", before: "don", capitalized: false, index: nil, corrections: [],
            correctionsForPrefix: { ["DON", "don't", "don’t", "Donor"] }, completions: { [] })
        #expect(words == ["don't", "Donor"])
    }
}
