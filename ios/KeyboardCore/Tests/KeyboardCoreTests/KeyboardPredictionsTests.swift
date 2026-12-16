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

    @Test func contractionsAndContinuationsStayWithinTheCurrentLine() {
        func first(_ text: String) -> String? {
            KeyboardPredictions.nextWords(before: text, capitalized: false, locked: false).first
        }
        #expect(first("I’ll ") == "be")
        #expect(first("I don't ") == "know")
        #expect(first("As soon ") == "as")
        #expect(first("Let you ") == "know")
        #expect(first("Let\nyou ") == "are")
        #expect(first("hello\n  ") == "I")
    }

    @Test func longerPhrasesWinWithoutCrossingLinesOrSentences() {
        func predict(_ before: String) -> String? {
            KeyboardPredictions.nextWords(before: before, capitalized: false, locked: false).first
        }
        #expect(predict("Please let me know ") == "if")
        #expect(predict("I’ll be there ") == "in")
        #expect(predict("How are you ") == "doing")
        #expect(predict("How\nare you ") == "going")
        #expect(predict("How. are you ") == "going")
        #expect(predict("How are you? ") == "I")
        #expect(KeyboardPredictions.matching("we", before: "Have a great we", capitalized: false) == ["weekend"])
    }

    @Test func wordsRespectCase() {
        let words = KeyboardPredictions.nextWords(before: "good ", capitalized: true, locked: false)
        #expect(words.first == "Morning")
        let caps = KeyboardPredictions.nextWords(before: "good ", capitalized: true, locked: true)
        #expect(caps.first == "MORNING")
    }

    @Test func phraseCompletionIsOptInAndRespectsCapsLock() {
        #expect(KeyboardPredictions.nextWords(before: "as soon ", capitalized: false, locked: false) == ["as"])
        #expect(KeyboardPredictions.nextWords(before: "as soon ", capitalized: true, locked: true,
                                              phrases: true) == ["AS POSSIBLE", "AS"])
    }

    @Test func learnedWordsAndLocalVocabularyRankOnlyWhenEnabled() {
        let corrections: [SwipeLearning.Record] = [
            .init(intended: "everyone", mistaken: "you", count: 2),
            .init(intended: "them", mistaken: "you", count: 1),
            .init(intended: "yourself", mistaken: "you", count: 3)
        ]
        let learned = KeyboardPredictions.nextWords(before: "Thank ", capitalized: false, locked: false,
                                                     corrections: corrections)
        #expect(learned == ["everyone", "you", "them"])
        #expect(KeyboardPredictions.nextWords(before: "Thank ", capitalized: false, locked: false,
                                              corrections: corrections, enabled: false).isEmpty)
        #expect(KeyboardPredictions.matching("y", before: "thank y", capitalized: false,
                                              vocabulary: ["yesterday", "you"]) == ["you", "yesterday"])
        #expect(KeyboardPredictions.matching("x", before: "thank x", capitalized: false).isEmpty)
    }
}
