import Foundation
import PersonalFlowContracts
import Testing
@testable import KeyboardCore

@Suite("Dictation failures and the top bar")
struct DictationFailureTests {
    @Test("A failed dictation is shown whatever else the bar could show")
    func failureFirst() {
        let flags: [WritableKeyPath<TopBar.Conditions, Bool>] = [
            \.blocked, \.editing, \.editMessage, \.editUndo, \.replacementUndo, \.correction,
            \.swipeMissed, \.swipeChoices, \.emoji, \.hasWork, \.dictationUndo
        ]
        for flag in flags {
            var now = TopBar.Conditions()
            now[keyPath: flag] = true
            let without = TopBar.showing(now)
            now.failed = true
            #expect(TopBar.showing(now) == .failed)
            #expect(without != .failed)
        }
    }

    @Test("Cancel says when the recording was kept, and offers it only then")
    func cancelled() {
        #expect(DictationFailure.cancelled(.dropped, id: "a") == nil)
        #expect(DictationFailure.cancelled(.kept, id: "a")?.retryID == "a")
        let unsaved = DictationFailure.cancelled(.unsaved, id: "a")
        #expect(unsaved != nil && unsaved?.retryID == nil)
    }

    @Test("The remaining order is unchanged")
    func order() {
        var now = TopBar.Conditions()
        #expect(TopBar.showing(now) == .suggestions)
        // Text in the field changes nothing: the words stay, and the wand is always beside them.
        now.hasWork = true
        #expect(TopBar.showing(now) == .suggestions)
        now.dictationUndo = true
        #expect(TopBar.showing(now) == .dictationUndo)
        now.correction = true
        #expect(TopBar.showing(now) == .correction)
        now.swipeChoices = true
        #expect(TopBar.showing(now) == .swipeChoices)
        now.editUndo = true
        #expect(TopBar.showing(now) == .editUndo)
        now.editMessage = true
        #expect(TopBar.showing(now) == .editMessage)

        now = TopBar.Conditions(typing: false, processing: true, swipeChoices: true)
        #expect(TopBar.showing(now) == .processing)
        now = TopBar.Conditions(blocked: true, hasWork: true)
        #expect(TopBar.showing(now) == .blockedTyping)
        now.hasWork = false
        #expect(TopBar.showing(now) == .blocked)
    }

    @Test("Each failure shows its own cause, and Retry only with a saved recording")
    func causes() {
        let offline = DictationFailure(CloudError(code: "network_unreachable", message: "No connection", retryable: true), retryID: "a")
        #expect(offline.symbol == "wifi.slash" && offline.message == "No connection" && offline.retryID == "a")
        let busy = DictationFailure(CloudError(code: "rate_limited", message: "Busy", retryable: true), retryID: nil)
        #expect(busy.symbol != "wifi.slash" && busy.retryID == nil)
        #expect(DictationFailure(.microphone, "x").symbol == "mic.slash.fill")
        #expect(!DictationFailure(CancellationError(), retryID: nil).message.contains("CancellationError"))
    }

    @Test("A dictation still belongs to its place after the host reports back, selection included")
    func samePlace() {
        let id = UUID()
        func field(_ before: String, _ revision: Int, selected: Bool = false) -> KeyboardDocument {
            KeyboardDocument(id: id, revision: revision, before: before, after: "", hasSelection: selected)
        }
        #expect(field("Hi ", 1).samePlace(as: field("Hi ", 3)))
        #expect(field("Hi ", 1, selected: true).samePlace(as: field("Hi ", 3, selected: true)))
        #expect(!field("Hi ", 1).samePlace(as: field("Hi", 1)))
        #expect(!field("Hi ", 1, selected: true).samePlace(as: field("Hi ", 1)))

        var place = DictationPlace(field("", 1))
        place.hostChanged(to: field("", 2))
        place.hostChanged(to: nil)
        #expect(place.isUnchanged(at: field("", 3)))
        #expect(!place.isUnchanged(at: nil))
        // Seen elsewhere, then on another blank line that looks the same.
        place.hostChanged(to: field("Hi ", 4))
        #expect(!place.isUnchanged(at: field("", 5)))
    }
}
