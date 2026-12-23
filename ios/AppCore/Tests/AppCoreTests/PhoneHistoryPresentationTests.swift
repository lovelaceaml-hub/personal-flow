import Foundation
import PersonalFlowContracts
import Testing
@testable import AppCore

@Suite("Phone history presentation")
struct PhoneHistoryPresentationTests {
    @Test func recoveryIncludesUncertainDeliveryAndRetryableFailures() {
        var item = HistoryItem(source: .iPhoneApp, state: .failedRetryable)
        #expect(PhoneHistoryPresentation.needsRecovery(item))
        item.state = .insertionUncertain
        #expect(PhoneHistoryPresentation.needsRecovery(item))
        item.state = .delivered
        #expect(!PhoneHistoryPresentation.needsRecovery(item))
        item.state = .cancelled
        #expect(!PhoneHistoryPresentation.needsRecovery(item))
    }

    @Test func editorPreservesRawTextWhenDeliveryIsMissing() {
        var item = HistoryItem(source: .iPhoneKeyboard, rawText: "Original words")
        #expect(PhoneHistoryPresentation.editableText(item) == "Original words")
        item.deliveredText = "Original words."
        #expect(PhoneHistoryPresentation.editableText(item) == "Original words.")
    }

    @Test func failuresShowTheirReason() {
        var item = HistoryItem(source: .iPhoneNote, state: .failedRetryable, audioRelPath: "a.wav")
        #expect(PhoneHistoryPresentation.problem(item) == "Not transcribed yet")
        item.errorCode = "unauthorized"
        item.errorMessage = "OpenAI rejected the API key"
        #expect(PhoneHistoryPresentation.problem(item) == "OpenAI rejected the API key")
        // Older bad-key failures were stored as cancelled, with their audio.
        item.state = .cancelled
        #expect(PhoneHistoryPresentation.problem(item) == "OpenAI rejected the API key")
        #expect(item.canRetry)
        item.errorCode = nil
        #expect(PhoneHistoryPresentation.problem(item) == nil, "Cancelled on purpose")
        item.state = .delivered
        #expect(PhoneHistoryPresentation.problem(item) == nil)
    }

    @Test func aDictationCancelledOnTheMacIsNotAProblem() {
        var item = HistoryItem(source: .macDictation, state: .cancelled, audioRelPath: "a.wav")
        item.errorCode = "cancelled"
        item.errorMessage = "Cancelled"
        #expect(PhoneHistoryPresentation.problem(item) == "Cancelled")
        #expect(item.canRetry)
        #expect(!PhoneHistoryPresentation.needsAttention(item))
        item.errorCode = "unauthorized"
        #expect(PhoneHistoryPresentation.needsAttention(item))
    }

    @Test func noteDraftTracksChangesAndNamesUntitledNotes() {
        let note = QuickNote(title: "Plan", body: "Call Sam", pinned: true, updatedAt: Date(timeIntervalSince1970: 1))
        var draft = NoteDraft(title: note.title, body: note.body)
        #expect(!draft.isChanged(from: note))
        draft.title = " "
        draft.body = "Call Sam at noon\nBring keys\n"
        #expect(draft.isChanged(from: note))
        let edited = draft.applied(to: note, now: Date(timeIntervalSince1970: 2))
        #expect(edited.id == note.id && edited.pinned)
        #expect(edited.title == "Call Sam at noon")
        #expect(edited.body == "Call Sam at noon\nBring keys")
        #expect(edited.updatedAt == Date(timeIntervalSince1970: 2))
        #expect(!NoteDraft(title: " ", body: "\n").canSave)
    }

    @Test func editingANoteNeverOverwritesANewerVersion() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pf-notes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = try FlowDatabase(rootDirectory: folder)
        try database.upsertNote(QuickNote(id: "n", title: "Plan", body: "One"))
        let shown = try #require(database.listNotes().first)
        let edited = NoteDraft(title: "Plan", body: "Two").applied(to: shown)
        #expect(try database.replaceNote(edited, ifUnchanged: shown))
        #expect(try !database.replaceNote(NoteDraft(title: "Plan", body: "Three").applied(to: shown), ifUnchanged: shown))
        #expect(database.listNotes().map(\.body) == ["Two"])
        var deleted = try #require(database.listNotes().first)
        let current = deleted
        deleted.deletedAt = Date()
        #expect(try database.replaceNote(deleted, ifUnchanged: current))
        #expect(database.listNotes().isEmpty)
    }
}
