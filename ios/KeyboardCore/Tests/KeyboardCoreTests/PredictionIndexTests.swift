import Testing
@testable import KeyboardCore

struct PredictionIndexTests {
    @Test func cachedDictionaryMatchesExistingLookup() {
        let words = ["Alderwick", "Ally", "Alden", "Zebra", "Alderwick Labs"]
        let index = KeyboardPredictions.VocabularyIndex(words)
        for prefix in ["a", "al", "ald", "alde", "alder", "ze", "zeb", "missing"] {
            let plain = KeyboardPredictions.matching(prefix, before: prefix, capitalized: false, vocabulary: words)
            let cached = KeyboardPredictions.matching(prefix, before: prefix, capitalized: false,
                                                     vocabulary: words, index: index)
            #expect(plain == cached)
        }
    }

    @Test func contextStopsAtSentenceAndLineBoundaries() {
        #expect(PhrasePredictions.continuations(before: "have a ", learned: []).contains("great day"))
        #expect(PhrasePredictions.continuations(before: "have a. ", learned: []).isEmpty)
        #expect(PhrasePredictions.continuations(before: "have a\n", learned: []).isEmpty)
        #expect(PhrasePredictions.completions(prefix: "gr", before: "have a gr", learned: []).first == "great day")
        #expect(PhrasePredictions.completions(prefix: "gr", before: "have a. gr", learned: []).isEmpty)
    }
}
