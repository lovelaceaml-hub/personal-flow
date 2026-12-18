import Foundation
import Testing
@testable import KeyboardCore

struct CorrectionPreferencesTests {
    @Test func learnsOnlyRepeatedExactUndoAndAcceptRestores() {
        var prefs = CorrectionPreferences()
        prefs.recordUndo(typed: "Your", replacement: "You're")
        #expect(!prefs.suppresses(typed: "your", replacement: "you’re"))
        prefs.recordUndo(typed: "your", replacement: "you’re")
        #expect(prefs.suppresses(typed: "YOUR", replacement: "YOU'RE"))
        #expect(!prefs.suppresses(typed: "your", replacement: "yours"))
        prefs.accept(typed: "your", replacement: "you're")
        #expect(prefs.isEmpty)
    }

    @Test func roundTripAndResetUseIsolatedDefaults() throws {
        let suite = "test.correction-preferences." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var prefs = CorrectionPreferences()
        for _ in 0..<2 { prefs.recordUndo(typed: "sampleword", replacement: "sample work") }
        prefs.saveLocal(defaults: defaults)
        let data = try #require(defaults.data(forKey: "keyboard.correctionPreferences.v1"))
        #expect(data.range(of: Data("sampleword".utf8)) == nil)
        var loaded = CorrectionPreferences.loadLocal(defaults: defaults)
        #expect(loaded.suppresses(typed: "sampleword", replacement: "sample work"))
        loaded.clear()
        loaded.saveLocal(defaults: defaults)
        #expect(CorrectionPreferences.loadLocal(defaults: defaults).isEmpty)
    }

    @Test func boundsAndMalformedData() throws {
        let suite = "test.correction-preferences." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data("bad".utf8), forKey: "keyboard.correctionPreferences.v1")
        #expect(CorrectionPreferences.loadLocal(defaults: defaults).isEmpty)
        var prefs = CorrectionPreferences()
        for i in 0..<140 {
            for _ in 0..<2 { prefs.recordUndo(typed: "word\(i)", replacement: "other") }
        }
        #expect(!prefs.suppresses(typed: "word0", replacement: "other"))
        #expect(prefs.suppresses(typed: "word139", replacement: "other"))
    }
}
