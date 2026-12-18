import Foundation
import Testing
@testable import KeyboardCore

struct LearnedVocabularyTests {
    @Test func learnsOnlyRepeatedSuffixesAndPhrases() {
        var words = LearnedVocabulary()
        let first = words.observe(["blue", "notebook"])
        let second = words.observe(["blue", "notebook"])
        #expect(!first)
        #expect(!second)
        #expect(words.entries.isEmpty)
        let third = words.observe(["blue", "notebook"])
        #expect(third)
        #expect(words.contains("notebook"))
        #expect(words.contains("blue notebook"))
        #expect(words.suggestions(before: "blue note", prefix: "note", phrases: true).contains("notebook"))
        #expect(words.suggestions(before: "blue note", prefix: "note", phrases: false).contains("notebook"))
        #expect(words.suggestions(before: "n", prefix: "n", phrases: true).isEmpty)
        #expect(words.suggestions(before: "blue ", prefix: "", phrases: true).contains("notebook"))
        #expect(words.suggestions(before: "blue ", prefix: "", phrases: false).isEmpty)
    }

    @Test func rejectsCodesAndShortcuts() {
        var words = LearnedVocabulary()
        for _ in 0..<4 {
            for input in ["ABC123", "URL", "myVariable", "a@b.com", "https", "token", "x", "1234", "foo_bar"] {
                let changed = words.observe([input])
                #expect(!changed)
            }
        }
        #expect(words.isEmpty)
    }

    @Test func continuationsRequireContiguousContext() {
        var words = LearnedVocabulary()
        for _ in 0..<3 {
            _ = words.observe(["I", "need", "coffee"])
            _ = words.observe(["need", "tea"])
            _ = words.observe(["blue", "notebook"])
            _ = words.observe(["bad123", "notebook"])
        }
        let matches = words.suggestions(before: "I need ", prefix: "", phrases: true)
        #expect(matches.first == "coffee")
        #expect(words.suggestions(before: "blue. ", prefix: "", phrases: true).isEmpty)
        #expect(words.suggestions(before: "blue\n", prefix: "", phrases: true).isEmpty)
        #expect(words.suggestions(before: "other ", prefix: "", phrases: true).isEmpty)
        #expect(words.suggestions(before: "other note", prefix: "note", phrases: true).contains("notebook"))
        _ = words.observe(["unique"])
        words.discardPending()
        let first = words.observe(["unique"])
        let second = words.observe(["unique"])
        #expect(!first)
        #expect(!second)
        #expect(words.contains("notebook"))
    }

    @Test func incrementalIndexReflectsRemovalAndNewPhrases() {
        var words = LearnedVocabulary()
        for _ in 0..<3 { _ = words.observe(["blue", "notebook"]) }
        #expect(words.suggestions(before: "blue ", prefix: "", phrases: true).contains("notebook"))
        words.forget("blue notebook")
        #expect(words.suggestions(before: "blue ", prefix: "", phrases: true).isEmpty)
        #expect(words.contains("notebook"))
        for _ in 0..<3 { _ = words.observe(["green", "notebook"]) }
        #expect(words.suggestions(before: "green ", prefix: "", phrases: true).contains("notebook"))
        #expect(words.suggestions(before: "blue ", prefix: "", phrases: true).isEmpty)
    }

    @Test func localRoundTripAndRemoval() throws {
        let suite = "test.learned-vocabulary." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var words = LearnedVocabulary()
        _ = words.observe(["unique"])
        _ = words.observe(["repeated"])
        _ = words.observe(["repeated"])
        _ = words.observe(["repeated"])
        words.saveLocal(defaults: defaults)
        var loaded = LearnedVocabulary.loadLocal(defaults: defaults)
        #expect(loaded.contains("repeated"))
        #expect(!loaded.contains("unique"))
        loaded.forget("repeated")
        #expect(!loaded.contains("repeated"))
        loaded.clear()
        loaded.saveLocal(defaults: defaults)
        #expect(LearnedVocabulary.loadLocal(defaults: defaults).isEmpty)
    }
}
