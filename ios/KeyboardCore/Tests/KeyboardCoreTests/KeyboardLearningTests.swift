import Foundation
import Testing
@testable import KeyboardCore

@MainActor
struct KeyboardLearningTests {
    @Test func sessionEndFlushesOnlyRepeatedEntriesAndPreservesReset() throws {
        let name = "keyboard.synthetic." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let state = KeyboardLearning(defaults: defaults)
        state.observe(["neverstored"])
        state.observe(["neverstored"])
        state.endSession()
        state.observe(["neverstored"])
        #expect(state.vocabulary.entries.isEmpty)
        #expect(defaults.object(forKey: LearnedVocabulary.storageKey) == nil)
        for _ in 0..<3 { state.observe(["silver", "notebook"]) }
        for _ in 0..<3 { state.observe(["evening", "walk"]) }
        state.endSession()
        let restored = KeyboardLearning(defaults: defaults)
        #expect(restored.vocabulary.contains("evening walk"))
        #expect(!restored.vocabulary.contains("neverstored"))
        restored.forget("evening walk")
        #expect(!LearnedVocabulary.loadLocal(defaults: defaults).contains("evening walk"))
        restored.clearVocabulary()
        restored.endSession()
        #expect(defaults.object(forKey: LearnedVocabulary.storageKey) == nil)
    }

    @Test func undoResetForgetsEveryPair() throws {
        let name = "keyboard.synthetic." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let state = KeyboardLearning(defaults: defaults)
        let pair = TapCorrection.Decision(typed: "teh", replacement: "the")
        for _ in 0..<2 {
            state.reject(pair, remember: true)
        }
        #expect(state.corrections.suppresses(typed: "teh", replacement: "the"))
        state.clearAdjustments()
        state.flush()
        #expect(CorrectionPreferences.loadLocal(defaults: defaults).isEmpty)
    }

    @Test func learnedTapPositionsAreDeleted() throws {
        let name = "keyboard.synthetic." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        KeyboardLearning.retired.forEach { defaults.set(Data([1]), forKey: $0) }
        _ = KeyboardLearning(defaults: defaults)
        #expect(KeyboardLearning.retired.allSatisfy { defaults.object(forKey: $0) == nil })
    }

    @Test func oneUndoStopsACorrectionWithoutSavingIt() throws {
        let name = "keyboard.synthetic." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let state = KeyboardLearning(defaults: defaults)
        state.reject(.init(typed: "teh", replacement: "the"), remember: false)
        #expect(state.corrections.suppresses(typed: "teh", replacement: "the"))
        #expect(defaults.object(forKey: CorrectionPreferences.storageKey) == nil)
        #expect(!KeyboardLearning(defaults: defaults).corrections.suppresses(typed: "teh", replacement: "the"))
        state.accept("teh", as: "the", remember: false)
        #expect(!state.corrections.suppresses(typed: "teh", replacement: "the"))
    }
}
