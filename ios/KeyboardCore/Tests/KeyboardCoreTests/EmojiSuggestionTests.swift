import Foundation
import Testing
@testable import KeyboardCore

@Suite("Emoji suggestions")
struct EmojiSuggestionTests {
    let index = EmojiSuggestions.shared
    let field = UUID()

    private func document(_ before: String, after: String = "", selected: Bool = false,
                          revision: Int = 1) -> KeyboardDocument {
        KeyboardDocument(id: field, revision: revision, before: before, after: after, hasSelection: selected)
    }

    @Test func matchesNamesPhrasesAndCase() {
        for (text, expected) in [("I LOVE", "❤️"), ("A red heart ", "❤️"), ("Thumbs UP", "👍"),
                                 ("Thank you", "🙏"), ("So happy", "😊"), ("love pizza", "🍕"),
                                 ("birthday", "🎂"), ("a butterfly", "🦋"), ("hello", "👋"),
                                 ("crying", "😢"), ("GOOD MORNING ", "☀️"), ("(cat", "🐱")] {
            let matches = index.matches(in: document(text))
            #expect(matches.first?.id == expected, "Expected \(expected) for \(text)")
            #expect(matches.count <= 3)
        }
        #expect(index.matches(in: document("pray")).first?.glyph(tone: 4) == "🙏🏾")
    }

    @Test func noSuggestionInIdentifiersOrForPartialWords() {
        for text in ["lov", "love.", "@love", "#cat", "abc_heart", "123dog", "cat  ", "heart\n",
                     "bad.apple", "https://example.com/dog", "don't", "another", ""] {
            #expect(index.matches(in: document(text)).isEmpty, "Unexpected emoji for \(text)")
        }
        #expect(index.matches(in: document("cat", after: "alog")).isEmpty)
        #expect(index.matches(in: document("cat", after: "’s")).isEmpty)
        #expect(index.matches(in: document("cat", selected: true)).isEmpty)
        #expect(index.matches(in: document("cat", after: "!")).first?.id == "🐱")
    }

    @Test func preservesWordsSpacesPunctuationAndRejectsStaleTargets() {
        for original in ["Love", "Love "] {
            let d = document(original, after: "!")
            let addition = EmojiSuggestions.insertion("❤️", from: d, at: d)
            #expect(original + (addition ?? "") + d.after == "Love ❤️!")
            #expect(EmojiSuggestions.insertion("❤️", from: d, at: document(original, after: "!", revision: 2)) == nil)
            #expect(EmojiSuggestions.insertion("❤️", from: d, at: document(original, after: "!", selected: true)) == nil)
        }
    }

    @Test func recordsOnlySelectedGlyphAndUsesSameRecentsAsPicker() throws {
        let key = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        EmojiRecents.record("👍🏾", defaults: defaults)
        EmojiRecents.record("❤️", defaults: defaults)
        EmojiRecents.record("👍🏾", defaults: defaults)
        #expect(defaults.stringArray(forKey: EmojiRecents.key) == ["👍🏾", "❤️"])
    }
}
