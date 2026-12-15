import Foundation
import Testing
@testable import KeyboardCore

@Suite("Local word predictions")
struct KeyboardPredictionsTests {
    @Test func oneAndTwoWordContexts() {
        func predict(_ before: String) -> [String] {
            KeyboardPredictions.nextWords(before: before, capitalized: false, locked: false)
        }
        #expect(predict("Thank ").first == "you")
        #expect(predict("Please let me ").first == "know")
        #expect(predict("I’m ").first == "going")
        #expect(predict("on my ").first == "way")
        #expect(predict("thank").isEmpty)
        #expect(predict("Good morning. ").first == "I")
    }

    @Test func singleLetterAndPhraseCompletion() {
        #expect(KeyboardPredictions.prefix(before: "thank y", after: nil) == "y")
        #expect(KeyboardPredictions.prefix(before: "thank y", after: "ou") == nil)
        #expect(KeyboardPredictions.prefix(before: "abc123a", after: nil) == nil)
        #expect(KeyboardPredictions.matching("y", before: "thank y", capitalized: false).first == "you")
        #expect(KeyboardPredictions.matching("mo", before: "good mo", capitalized: false).first == "morning")
    }

    @Test func wordsRespectCase() {
        let words = KeyboardPredictions.nextWords(before: "good ", capitalized: true, locked: false)
        #expect(words.first == "Morning")
        let caps = KeyboardPredictions.nextWords(before: "good ", capitalized: true, locked: true)
        #expect(caps.first == "MORNING")
    }
}
