import Foundation
import Testing
@testable import KeyboardCore

struct SwipeLearningTests {
    private let english: (String) -> Bool = { ["hello", "help", "world", "word", "were", "we"].contains($0) }

    @Test func correctionOnlySwapsCloseAlternativesAlreadyPresent() {
        var learning = SwipeLearning()
        learning.rememberCorrection("help", replacing: "hello", isEnglishWord: english)
        let input = [SwipeDecoder.Candidate(word: "hello", score: 0.2),
                     SwipeDecoder.Candidate(word: "world", score: 0.3),
                     SwipeDecoder.Candidate(word: "help", score: 0.4)]
        #expect(learning.rerank(input, enabled: true).map(\.word) == ["help", "world", "hello"])
        #expect(learning.rerank(input, enabled: false) == input)
        #expect(learning.rerank([input[0], input[1]], enabled: true) == [input[0], input[1]])
    }

    @Test func unrelatedGestureAndWeakMatchCannotBePoisoned() {
        var learning = SwipeLearning()
        learning.rememberCorrection("help", replacing: "hello", isEnglishWord: english)
        let unrelated = [SwipeDecoder.Candidate(word: "world", score: 0.1),
                         SwipeDecoder.Candidate(word: "word", score: 0.2)]
        #expect(learning.rerank(unrelated, enabled: true) == unrelated)
        let weak = [SwipeDecoder.Candidate(word: "hello", score: 0.1),
                    SwipeDecoder.Candidate(word: "help", score: 0.5)]
        #expect(learning.rerank(weak, enabled: true) == weak)
    }

    @Test func rejectsUnknownNonEnglishAndLongWords() {
        var learning = SwipeLearning()
        learning.rememberCorrection("héllo", replacing: "world", isEnglishWord: english)
        learning.rememberCorrection("outside", replacing: "world", isEnglishWord: english)
        learning.rememberCorrection("waytoolongtobeavalidswipeterm", replacing: "world", isEnglishWord: english)
        #expect(learning.corrections.isEmpty)
    }

    @Test func repeatsSaturateAndForgetAndClearWork() {
        let suite = "SwipeLearningTests-clear-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var learning = SwipeLearning()
        for _ in 0..<12 { learning.rememberCorrection("help", replacing: "hello", isEnglishWord: english) }
        #expect(learning.corrections == [.init(intended: "help", mistaken: "hello", count: 5)])
        learning.forget("help", replacing: "hello")
        #expect(learning.corrections.isEmpty)
        learning.rememberCorrection("help", replacing: "hello", isEnglishWord: english)
        learning.clear(from: defaults)
        #expect(learning.corrections.isEmpty)
    }

    @Test func reverseCorrectionReplacesTheEarlierPairAndDuplicateRecordsNormalize() {
        var learning = SwipeLearning()
        learning.rememberCorrection("help", replacing: "hello", isEnglishWord: english)
        learning.rememberCorrection("hello", replacing: "help", isEnglishWord: english)
        #expect(learning.corrections == [.init(intended: "hello", mistaken: "help", count: 1)])

        let duplicated = SwipeLearning(corrections: [
            .init(intended: "Help", mistaken: "Hello", count: 2),
            .init(intended: "help", mistaken: "hello", count: 4)
        ])
        #expect(duplicated.corrections == [.init(intended: "help", mistaken: "hello", count: 4)])
    }

    @Test func correctionMemoryHasAFixedCapacityAndRoundTrips() throws {
        var learning = SwipeLearning()
        for (intended, mistaken) in [("help", "hello"), ("word", "world")] {
            learning.rememberCorrection(intended, replacing: mistaken, isEnglishWord: english)
        }
        let encoded = try JSONEncoder().encode(learning)
        #expect(try JSONDecoder().decode(SwipeLearning.self, from: encoded) == learning)
        let validWord: (String) -> Bool = { $0.count >= 2 }
        for index in 0..<70 {
            let suffix = String(UnicodeScalar(97 + index % 26)!)
                + String(UnicodeScalar(97 + index / 26)!)
            learning.rememberCorrection("target\(suffix)", replacing: "source\(suffix)", isEnglishWord: validWord)
        }
        #expect(learning.corrections.count == SwipeLearning.maximumCorrections)
        #expect(learning.corrections.first?.intended == "targetga")
    }

    @Test func localPersistenceIsBoundedValidatedAndClearRemovesStoredData() {
        let suite = "SwipeLearningTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        var learning = SwipeLearning()
        learning.rememberCorrection("help", replacing: "hello", isEnglishWord: english)
        learning.saveLocal(to: defaults)
        #expect(SwipeLearning.loadLocal(from: defaults) == learning)

        defaults.set(Data(repeating: 0, count: 33 * 1024), forKey: SwipeLearning.defaultsKey)
        #expect(SwipeLearning.loadLocal(from: defaults).corrections.isEmpty)
        #expect(defaults.data(forKey: SwipeLearning.defaultsKey) == nil)

        learning.saveLocal(to: defaults)
        learning.clear(from: defaults)
        #expect(defaults.data(forKey: SwipeLearning.defaultsKey) == nil)
        #expect(learning.corrections.isEmpty)
    }

    @Test func rerankingUsesOnlyTopThreeAndAbsoluteScoreGap() {
        var learning = SwipeLearning()
        learning.rememberCorrection("help", replacing: "hello", isEnglishWord: english)
        let topThreeOnly = [SwipeDecoder.Candidate(word: "world", score: 0.1),
                            SwipeDecoder.Candidate(word: "word", score: 0.2),
                            SwipeDecoder.Candidate(word: "were", score: 0.3),
                            SwipeDecoder.Candidate(word: "hello", score: 0.31),
                            SwipeDecoder.Candidate(word: "help", score: 0.32)]
        #expect(learning.rerank(topThreeOnly, enabled: true) == topThreeOnly)

        let nearPair = [SwipeDecoder.Candidate(word: "hello", score: 0.35),
                        SwipeDecoder.Candidate(word: "help", score: 0.2)]
        #expect(learning.rerank(nearPair, enabled: true).map(\.word) == ["help", "hello"])
    }

    @Test func contractionsWithTheSamePathCanBeLearned() {
        var learning = SwipeLearning()
        learning.rememberCorrection("We’re", replacing: "were", isEnglishWord: SwipeDecoder.english.containsWord)
        #expect(learning.corrections == [.init(intended: "we're", mistaken: "were", count: 1)])
        let input = [SwipeDecoder.Candidate(word: "were", score: 0.1), SwipeDecoder.Candidate(word: "we're", score: 0.2)]
        #expect(learning.rerank(input, enabled: true).map(\.word) == ["we're", "were"])
        for word in ["'tis", "we'", "we''re"] {
            learning.rememberCorrection(word, replacing: "were", isEnglishWord: { _ in true })
        }
        #expect(learning.corrections.count == 1)
    }
}
