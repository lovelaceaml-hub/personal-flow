import Foundation
import Testing
@testable import PersonalFlowContracts

@Suite("Quick Note editing")
struct QuickNoteEditingTests {
    @Test func searchUsesTitleAndBodyAndKeepsOrdering() {
        let a = QuickNote(title: "Café", body: "Monday schedule", pinned: true)
        let b = QuickNote(title: "Monday", body: "Meet at the cafe")
        let c = QuickNote(title: "Schedule", body: "Tuesday")
        let notes = [a, b, c]
        #expect(QuickNote.matching("  monday  cafe ", in: notes) == [a, b])
        #expect(QuickNote.matching("  ", in: notes) == notes)
        #expect(QuickNote.matching("missing", in: notes).isEmpty)
    }

    @Test func pinsPersistSortAndSurviveEditsAndSync() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let device = try FlowDatabase(rootDirectory: root)
        let syncedDevice = try FlowDatabase(rootDirectory: root)
        let baseline = Date(timeIntervalSince1970: 1_700_000_000)
        var recent = QuickNote(title: "Recent", body: "newer", pinned: false)
        recent.updatedAt = baseline.addingTimeInterval(20)
        var pinned = QuickNote(title: "Pinned", body: "keep visible", pinned: true)
        pinned.updatedAt = baseline
        try device.upsertNote(recent)
        try device.upsertNote(pinned)

        #expect(device.listNotes().map(\.title) == ["Pinned", "Recent"])
        var editedPinned = try #require(device.listNotes().first)
        editedPinned.body = "edited text"
        editedPinned.updatedAt = baseline.addingTimeInterval(30)
        #expect(try device.replaceNote(editedPinned, ifUnchanged: pinned))
        #expect(device.listNotes().first?.pinned == true)

        let synchronized = try #require(syncedDevice.listNotes().first)
        #expect(synchronized.title == "Pinned")
        #expect(synchronized.body == "edited text")
        #expect(synchronized.pinned)
        #expect(syncedDevice.listNotes().map(\.title) == ["Pinned", "Recent"])

        var unpinned = synchronized
        unpinned.pinned = false
        unpinned.updatedAt = baseline.addingTimeInterval(40)
        try syncedDevice.upsertNote(unpinned)
        #expect(try !device.replaceNote(pinned, ifUnchanged: editedPinned))
        #expect(device.listNotes().first?.pinned == false)
    }

    @Test func staleEditorsCannotOverwriteOrResurrectNotes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let editor = try FlowDatabase(rootDirectory: root)
        let sync = try FlowDatabase(rootDirectory: root)
        try editor.upsertNote(QuickNote(title: "Test", body: "First"))
        let first = try #require(editor.listNotes().first)
        var revised = first
        revised.body = "Revised"
        revised.updatedAt = first.updatedAt.addingTimeInterval(1)
        #expect(try editor.replaceNote(revised, ifUnchanged: first))
        let saved = try #require(sync.listNotes().first)
        #expect(saved.body == "Revised")
        var other = saved
        other.body = "From another device"
        // A change with an identical timestamp must also prevent a stale write.
        try sync.upsertNote(other)
        #expect(try !editor.replaceNote(first, ifUnchanged: saved))
        #expect(editor.listNotes().first?.body == other.body)
        var deleted = other
        deleted.deletedAt = Date()
        #expect(try sync.replaceNote(deleted, ifUnchanged: other))
        #expect(try !editor.replaceNote(first, ifUnchanged: other))
        #expect(editor.listNotes().isEmpty)
    }
}
