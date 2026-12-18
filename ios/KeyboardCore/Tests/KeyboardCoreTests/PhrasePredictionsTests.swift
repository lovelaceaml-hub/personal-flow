import Testing
@testable import KeyboardCore

struct PhrasePredictionsTests {
    @Test func offersOnlyUntypedSuffixAndRespectsOptIn() {
        #expect(PhrasePredictions.continuations(before: "on my ", learned: []).first == nil)
        #expect(PhrasePredictions.continuations(before: "on my\n", learned: []).isEmpty)
        #expect(PhrasePredictions.continuations(before: "on my", learned: []).isEmpty)
        let off = KeyboardPredictions.nextWords(before: "have a great ", capitalized: false, locked: false)
        let on = KeyboardPredictions.nextWords(before: "have a ", capitalized: false, locked: false, phrases: true)
        #expect(off.first == "day")
        #expect(on.first == "great day")
    }

    @Test func completesCurrentPrefixAndPreservesCase() {
        #expect(PhrasePredictions.completions(prefix: "gr", before: "have a gr", learned: []).first == "great day")
        #expect(PhrasePredictions.completions(prefix: "GR", before: "have a GR", learned: []).first == "GREAT DAY")
        let suggestions = KeyboardPredictions.suggestionWords(
            for: "gr", before: "have a gr", capitalized: false, vocabulary: [], corrections: [],
            guesses: { [] }, completions: { [] }, phrases: true)
        #expect(suggestions.contains("great day"))
        #expect(suggestions.count <= 2)
    }

    @Test func prefilteredPersonalCandidatesRespectToggleAndRanking() {
        let learned = ["send report", "send details", "send report", "bad @example.com"]
        #expect(PhrasePredictions.continuations(before: "please ", learned: learned).prefix(2) == ["send report", "send details"])
        let single = PhrasePredictions.continuations(before: "please ", learned: learned, phrases: false)
        #expect(single.isEmpty)
        let words = KeyboardPredictions.nextWords(before: "please ", capitalized: true, locked: true,
                                                   phrases: true, learned: learned)
        #expect(words.first == "SEND REPORT")
        #expect(PhrasePredictions.completions(prefix: "se", before: "please se", learned: learned, phrases: false).isEmpty)
        #expect(PhrasePredictions.completions(prefix: "se", before: "please se", learned: learned).first == "send report")
    }

    @Test func specificDictionaryMatchRetainsSlotAndOneLetterStaysOrdinary() {
        let suggestions = KeyboardPredictions.suggestionWords(
            for: "al", before: "al", capitalized: false, vocabulary: ["Ally"], corrections: [],
            guesses: { [] }, completions: { [] }, learned: ["also go"], phrases: true)
        #expect(suggestions.contains("Ally"))
        #expect(suggestions.contains("also go"))
        #expect(KeyboardPredictions.suggestionWords(
            for: "a", before: "a", capitalized: false, vocabulary: ["Alderwick"], corrections: [],
            guesses: { [] }, completions: { [] }, learned: ["another day"], phrases: true) == ["and", "are"])
    }

    @Test func stopsAtLineAndSentenceBoundariesAndDeduplicates() {
        #expect(PhrasePredictions.continuations(before: "have a. ", learned: []).isEmpty)
        #expect(PhrasePredictions.continuations(before: "have a\nother ", learned: []).isEmpty)
        let options = PhrasePredictions.continuations(before: "please ", learned: ["let me know", "Let me know"])
        #expect(options.filter { $0.lowercased() == "let me know" }.count == 1)
    }
}
