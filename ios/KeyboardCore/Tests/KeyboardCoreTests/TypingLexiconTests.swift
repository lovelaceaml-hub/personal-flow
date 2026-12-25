import XCTest
@testable import KeyboardCore

final class TypingLexiconTests: XCTestCase {
    func testFrequencyAndSupplements() {
        XCTAssertGreaterThan(TypingLexicon.frequency("The") ?? 0, 7)
        XCTAssertNil(TypingLexicon.frequency("qzxvplugh"))
        for word in ["redundancy", "enhancing", "obviously", "receiving"] {
            XCTAssertNotNil(TypingLexicon.frequency(word))
        }
    }

    func testCompletionsAreRankedAndBounded() {
        let words = TypingLexicon.completions("RECEIV", limit: 5)
        XCTAssertFalse(words.isEmpty)
        XCTAssertTrue(words.allSatisfy { $0.hasPrefix("receiv") })
        XCTAssertLessThanOrEqual(words.count, 5)
        let scores = words.compactMap(TypingLexicon.frequency)
        XCTAssertEqual(scores, scores.sorted(by: >))
        XCTAssertEqual(TypingLexicon.completions("", limit: 1), ["the"])
        XCTAssertEqual(TypingLexicon.completions("the", limit: 0), [])
    }

    func testEverydayWordsServeTapsAndSwipes() {
        let bundled = Set(TypingLexicon.bundledWords.map { TypingLexicon.normalized($0.0) })
        let extra = TypingLexicon.everydayWords.map { TypingLexicon.normalized($0.0) }
        XCTAssertEqual(extra.count, Set(extra).count)
        XCTAssertTrue(bundled.isDisjoint(with: extra))
        for word in extra {
            XCTAssertNotNil(TypingLexicon.frequency(word), word)
            XCTAssertTrue(SwipeDecoder.english.containsWord(word), word)
        }
    }
}
