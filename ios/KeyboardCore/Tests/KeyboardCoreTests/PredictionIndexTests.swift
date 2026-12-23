import Testing
@testable import KeyboardCore

struct PredictionIndexTests {
    @Test func contextStopsAtSentenceAndLineBoundaries() {
        #expect(PhrasePredictions.continuations(before: "have a ", learned: []).contains("great day"))
        #expect(PhrasePredictions.continuations(before: "have a. ", learned: []).isEmpty)
        #expect(PhrasePredictions.continuations(before: "have a\n", learned: []).isEmpty)
        #expect(PhrasePredictions.completions(prefix: "gr", before: "have a gr", learned: []).first == "great day")
        #expect(PhrasePredictions.completions(prefix: "gr", before: "have a. gr", learned: []).isEmpty)
    }
}
