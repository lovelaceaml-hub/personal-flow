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

    @Test func tapAndUndoResetCancelsPendingWrites() throws {
        let name = "keyboard.synthetic." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let state = KeyboardLearning(defaults: defaults)
        let pair = TapCorrection.Decision(typed: "teh", replacement: "the")
        for _ in 0..<2 {
            state.observeTaps([.init(layout: .portrait, letter: "e", x: 0.1, y: 0)])
            state.reject(pair, remember: true)
        }
        #expect(!state.taps.isEmpty)
        #expect(state.corrections.suppresses(typed: "teh", replacement: "the"))
        state.clearAdjustments()
        state.flush()
        #expect(TapCalibration.loadLocal(defaults: defaults).isEmpty)
        #expect(CorrectionPreferences.loadLocal(defaults: defaults).isEmpty)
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
