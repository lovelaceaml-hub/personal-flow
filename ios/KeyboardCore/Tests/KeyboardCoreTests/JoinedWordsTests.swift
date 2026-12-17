import XCTest
@testable import KeyboardCore

final class JoinedWordsTests: XCTestCase {
    func testEverydayMissingSpaces() {
        let examples = [
            "thankyou": "thank you", "howareyou": "how are you",
            "goodmorning": "good morning", "inthe": "in the",
            "canyou": "can you", "onmyway": "on my way",
            "letmeknow": "let me know", "alot": "a lot",
            "iwould": "I would", "ilove": "I love", "iwant": "I want",
            "ithink": "I think", "imgoing": "I'm going", "iam": "I am", "needto": "need to", "thisis": "this is"
        ]
        for (typed, expected) in examples {
            XCTAssertEqual(JoinedWords.repair(typed, before: "Hello " + typed,
                                               after: " ", personalWords: []), expected, typed)
        }
    }

    func testProtectsWordsNamesAndContexts() {
        for word in ["today", "someone", "already", "into", "everyday", "therapist",
                     "cannot", "whatever", "notebook"] {
            XCTAssertNil(JoinedWords.repair(word, before: "Use " + word,
                                             after: nil, personalWords: []), word)
        }
        XCTAssertNil(JoinedWords.repair("thankyou", before: "thankyou",
                                         after: nil, personalWords: ["thankyou"]))
        for before in ["ThAnkyou", "THANKYOU", "www.thankyou", "a@thankyou",
                       "foo/thankyou", "foo_thankyou", "let x = `thankyou"] {
            XCTAssertNil(JoinedWords.repair("thankyou", before: before,
                                             after: nil, personalWords: []), before)
        }
        for after in ["you", "123", "@example.com", ".com", "/path"] {
            XCTAssertNil(JoinedWords.repair("thankyou", before: "thankyou",
                                             after: after, personalWords: []), after)
        }
    }

    func testSentenceInitialAndPunctuation() {
        XCTAssertEqual(JoinedWords.repair("thankyou", before: "Thankyou",
                                           after: ". ", personalWords: []), "thank you")
        XCTAssertNil(JoinedWords.repair("thankyou", before: "Hello Thankyou",
                                         after: nil, personalWords: []))
    }

    func testSingleLetterWordsArePartOfPhrases() {
        for pair in ["alittle": "a little", "havea": "have a", "afew": "a few", "witha": "with a"] {
            XCTAssertEqual(JoinedWords.repair(pair.key, before: pair.key, after: nil, personalWords: []), pair.value)
        }
    }

    func testCorpusBackedSplit() {
        XCTAssertEqual(JoinedWords.repair("rightnow", before: "rightnow",
                                           after: nil, personalWords: []), "right now")
        XCTAssertEqual(JoinedWords.repair("rightnow", before: "Rightnow",
                                           after: nil, personalWords: []), "right now")
    }
}
