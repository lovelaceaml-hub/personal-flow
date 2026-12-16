import Foundation
import Testing
@testable import KeyboardCore

@Suite("Local keyboard dictionary")
struct KeyboardDictionaryTests {
    private func syntheticWord(_ value: Int) -> String {
        var number = value
        var suffix = ""
        repeat {
            suffix = String(UnicodeScalar(97 + number % 26)!) + suffix
            number /= 26
        } while number > 0
        return "word" + suffix
    }

    @Test("Accepts only bounded alphabetic words")
    func validation() {
        for word in ["hi", "Anthony", "keyboard", "abcdefghijklmnopqrstuvwx"] {
            #expect(KeyboardDictionary.canAdd(word))
        }
        for word in ["", "a", "1st", "one word", "hello@example.com", "https://site", "can't",
                     "waytoolongwordthatisoverlimit"] {
            #expect(!KeyboardDictionary.canAdd(word))
        }
    }

    @Test("Deduplicates case variants and enforces the fixed bound")
    func deduplicationAndBound() {
        var dictionary = KeyboardDictionary(words: ["Anthony", "anthony", "Reminders"])
        #expect(dictionary.words == ["anthony", "reminders"])
        dictionary.add("ANTHONY")
        dictionary.add("Notebook")
        #expect(dictionary.words == ["notebook", "anthony", "reminders"])

        dictionary = KeyboardDictionary(words: (0..<200).map(syntheticWord))
        #expect(dictionary.words.count == KeyboardDictionary.maximumWordCount)
        #expect(dictionary.words.first == syntheticWord(0))
    }

    @Test("Saves and loads only validated local words")
    func persistence() throws {
        let suite = "KeyboardDictionaryTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var dictionary = KeyboardDictionary()
        dictionary.add(" Anthony ")
        dictionary.add("Reminder")
        dictionary.saveLocal(defaults: defaults)
        #expect(KeyboardDictionary.loadLocal(defaults: defaults).words == ["reminder", "anthony"])

        dictionary.remove("ANTHONY")
        dictionary.saveLocal(defaults: defaults)
        #expect(KeyboardDictionary.loadLocal(defaults: defaults).words == ["reminder"])
    }

    @Test("Ignores corrupt or oversized stored data")
    func corruptData() throws {
        let suite = "KeyboardDictionaryTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(Data(repeating: 0xFF, count: 64), forKey: KeyboardDictionary.defaultsKey)
        #expect(KeyboardDictionary.loadLocal(defaults: defaults).words.isEmpty)
        defaults.set(Data(repeating: 0x20, count: 17_000), forKey: KeyboardDictionary.defaultsKey)
        #expect(KeyboardDictionary.loadLocal(defaults: defaults).words.isEmpty)
    }
}
