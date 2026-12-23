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
        _ = words.observe(["zaylee"])
        words.discardPending()
        let first = words.observe(["zaylee"])
        let second = words.observe(["zaylee"])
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
        _ = words.observe(["zaylee"])
        _ = words.observe(["trellis"])
        _ = words.observe(["trellis"])
        _ = words.observe(["trellis"])
        words.saveLocal(defaults: defaults)
        var loaded = LearnedVocabulary.loadLocal(defaults: defaults)
        #expect(loaded.contains("trellis"))
        #expect(!loaded.contains("zaylee"))
        loaded.forget("trellis")
        #expect(!loaded.contains("trellis"))
        loaded.clear()
        loaded.saveLocal(defaults: defaults)
        #expect(LearnedVocabulary.loadLocal(defaults: defaults).isEmpty)
    }

    @Test func namesAreLearnedAmongOrdinaryWords() {
        var words = LearnedVocabulary()
        let filler = Array(TypingLexicon.completions("", limit: 200))
        for round in 0..<3 {
            for word in filler[(round * 50)..<(round * 50 + 50)] { words.observe([word]) }
            words.observe(["with", "Zaylee"])
        }
        #expect(words.contains("zaylee"))
        #expect(words.entries.contains("Zaylee"))
        #expect(words.suggestions(before: "with ", prefix: "", phrases: true) == ["Zaylee"])
        #expect(words.suggestions(before: "zay", prefix: "zay", phrases: false) == ["Zaylee"])
        for _ in 0..<5 { words.observe(["people"]) }
        #expect(!words.contains("people"))
    }

    @Test func pendingWordsAreForgottenOldestFirst() {
        func name(_ i: Int) -> String {
            "zo" + String(UnicodeScalar(UInt8(97 + i / 26))) + String(UnicodeScalar(UInt8(97 + i % 26))) + "x"
        }
        var words = LearnedVocabulary()
        for i in 0..<500 { words.observe([name(i)]) }
        for _ in 0..<2 { words.observe([name(499)]) }
        #expect(words.contains(name(499)))
        for i in 500..<600 { words.observe([name(i)]) }
        for _ in 0..<2 { words.observe([name(0)]) }
        #expect(!words.contains(name(0)))
        for _ in 0..<2 { words.observe([name(400)]) }
        #expect(words.contains(name(400)))
    }

    @Test func capitalsRoundTripAndOlderEntriesStillLoad() throws {
        let suite = "test.learned-vocabulary." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var words = LearnedVocabulary()
        for _ in 0..<3 { words.observe(["when", "i", "zaylee"]) }
        words.observe(["Zaylee"])
        #expect(words.entries.contains("zaylee"))
        for _ in 0..<3 { words.observe(["Trellis"]) }
        words.saveLocal(defaults: defaults)
        let loaded = LearnedVocabulary.loadLocal(defaults: defaults)
        #expect(Set(loaded.entries) == Set(words.entries))
        #expect(loaded.entries.contains("Trellis"))
        #expect(loaded.entries.contains("when I zaylee"))
        defaults.set(Data(#"{"version":1,"entries":[{"text":"when i get","count":4,"order":9}]}"#.utf8),
                     forKey: LearnedVocabulary.storageKey)
        #expect(LearnedVocabulary.loadLocal(defaults: defaults).entries == ["when I get"])
    }

    @Test func unclearSpellingsAreLearnedOnlyAsNames() {
        let weak = TapCorrection.Ranking(words: ["Kaylee"], confident: false)
        func observes(_ word: String, automatic: Bool = false, _ ranking: TapCorrection.Ranking?) -> Bool {
            LearnedVocabulary.shouldObserve(word, automaticInitial: automatic, ranking: ranking)
        }
        #expect(observes("zaylee", nil))
        #expect(observes("Zaylee", weak))
        #expect(!observes("Zaylee", automatic: true, weak))
        #expect(!observes("zaylee", weak))
        // A clear correction that was not applied has been rejected.
        #expect(observes("teh", .init(words: ["the"], confident: true)))
    }
}
