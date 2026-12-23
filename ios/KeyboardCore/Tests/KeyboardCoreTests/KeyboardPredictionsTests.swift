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
                                              index: .init(["yesterday", "you"])) == ["you", "yes"])
        #expect(KeyboardPredictions.matching("x", before: "thank x", capitalized: false).isEmpty)
    }

    @Test func oneLetterUsesCommonWordsAndContextWithoutQueryingSystem() {
        func suggestions(_ prefix: String, before: String, capitalized: Bool = false) -> [String] {
            KeyboardPredictions.suggestionWords(
                for: prefix, before: before, capitalized: capitalized,
                index: .init(["Aventrelia", "Yovane", "a@example.invalid"]), corrections: [],
                guesses: {
                    Issue.record("A single letter must not query the spelling checker")
                    return ["Aventrelia"]
                },
                completions: {
                    Issue.record("A single letter must not query system completions")
                    return ["Aventrelia", "a@example.invalid"]
                }
            )
        }
        #expect(suggestions("a", before: "a") == ["and", "are"])
        #expect(suggestions("A", before: "A", capitalized: true) == ["And", "Are"])
        #expect(suggestions("a", before: "I a").first == "am")
        #expect(suggestions("y", before: "thank y").first == "you")
    }

    @Test func personalMatchesNeedSpecificPrefixesAcrossAllSources() {
        func suggestions(_ prefix: String) -> [String] {
            KeyboardPredictions.suggestionWords(
                for: prefix, before: prefix, capitalized: false,
                index: .init(["Avenor", "Aventrelia"]), corrections: [],
                guesses: { ["avenor", "aventrelia", "av@example.invalid"] },
                completions: { ["Avenor", "Aventrelia", "Av", "Avenlorin"] }
            )
        }
        #expect(suggestions("av").isEmpty)
        #expect(suggestions("ave") == ["Avenor"])
        #expect(suggestions("aven") == ["Avenor", "Avenlorin"])
        #expect(suggestions("avent").first == "Aventrelia")
    }

    @Test func lateLibraryMatchesRankByRemainingLettersAndKeepSavedCase() {
        let earlierWords = (0..<100).map { "aaa" + String(repeating: "a", count: $0) }
        let vocabulary = earlierWords + ["zEnofranelia", "zEnoral", "Zenov", "Zenoria"]
        let suggestions = KeyboardPredictions.suggestionWords(
            for: "Zeno", before: "Zeno", capitalized: true,
            index: .init(vocabulary), corrections: [],
            guesses: { ["zenov", "zone"] },
            completions: { ["Zone"] }
        )
        #expect(suggestions == ["Zenov", "zone"])
        #expect(KeyboardPredictions.matching("zen", before: "zen", capitalized: false,
                                             index: .init(["zEnoral"])) == ["zEnoral"])
    }

    @Test func systemGuessesAndCompletionsStillFillAvailableSlots() {
        let suggestions = KeyboardPredictions.suggestionWords(
            for: "sen", before: "I will sen", capitalized: false,
            index: nil, corrections: [],
            guesses: { ["sen", "send", "SEND"] },
            completions: { ["Send", "sent"] }
        )
        #expect(suggestions == ["send", "sent"])
    }

    @Test func theTypedWordComesFirstWhenItWouldChange() {
        #expect(KeyboardPredictions.keepingLiteral("teh", correction: "the", in: ["the", "ten"]) == ["teh", "the", "ten"])
        #expect(KeyboardPredictions.keepingLiteral("teh", correction: "the", in: ["Tehama", "the"]) == ["teh", "the", "Tehama"])
        #expect(KeyboardPredictions.keepingLiteral("im", correction: "I'm", in: ["I'm"]) == ["im", "I'm"])
    }
}
