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

    @Test func oneRejectionHoldsForTheSessionAndIsNotSaved() throws {
        let suite = "test.correction-preferences." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var prefs = CorrectionPreferences()
        prefs.rejectForSession(typed: "sampleword", replacement: "sample work")
        #expect(prefs.suppresses(typed: "Sampleword", replacement: "sample work"))
        #expect(!prefs.suppresses(typed: "sampleword", replacement: "other"))
        prefs.saveLocal(defaults: defaults)
        #expect(defaults.object(forKey: CorrectionPreferences.storageKey) == nil)
        for _ in 0..<2 { prefs.recordUndo(typed: "kept", replacement: "keep") }
        #expect(!prefs.sessionOnly.suppresses(typed: "kept", replacement: "keep"))
        #expect(prefs.sessionOnly.suppresses(typed: "sampleword", replacement: "sample work"))
        prefs.accept(typed: "kept", replacement: "keep", remember: false)
        #expect(prefs.suppresses(typed: "kept", replacement: "keep"))
        prefs.accept(typed: "sampleword", replacement: "sample work")
        #expect(!prefs.suppresses(typed: "sampleword", replacement: "sample work"))
    }

    @Test func deletingACorrectionAndRetypingRejectsIt() {
        let field = UUID()
        let edit = TapCorrection.Decision(typed: "cuando", replacement: "can do")
        var retype = CorrectionRetype(edit, before: "We saw cuando", in: field)
        // The same word again, further on or in a new message, is a new correction.
        #expect(!retype.isRejection(of: edit, before: "We saw cuando", in: field))
        retype.didDelete(before: "We saw can")
        #expect(!retype.isRejection(of: edit, before: "We saw cuando", in: field))
        retype.didDelete(before: "We saw ")
        #expect(retype.isRejection(of: edit, before: "We saw cuando", in: field))
        #expect(!retype.isRejection(of: edit, before: "We saw it cuando", in: field))
        #expect(!retype.isRejection(of: edit, before: "We saw cuando", in: UUID()))
        #expect(!retype.isRejection(of: .init(typed: "cuando", replacement: "quando"), before: "We saw cuando", in: field))
    }
}
