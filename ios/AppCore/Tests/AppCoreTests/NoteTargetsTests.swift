import Foundation
import Testing
@testable import AppCore

@Suite("Note targets")
struct NoteTargetsTests {
    @Test func aRecordingKeepsItsNoteUntilTheWordsAreIn() throws {
        let name = "note-targets-\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        NoteTargets(store: store).set("lamps", for: "a") { _ in true }
        // As after the app was closed.
        let later = NoteTargets(store: store)
        later.set("shelf", for: "b") { $0 == "a" }
        #expect(later.note(for: "a") == "lamps" && later.note(for: "b") == "shelf")
        #expect(later.take("a") == "lamps")
        #expect(later.take("a") == nil)
        later.set("shelf", for: "c") { _ in false }
        #expect(later.note(for: "b") == nil && later.note(for: "c") == "shelf")
    }
}
