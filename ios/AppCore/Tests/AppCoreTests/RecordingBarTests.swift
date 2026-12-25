import Foundation
import PersonalFlowContracts
import Testing
@testable import AppCore

@Suite("Recording bar")
struct RecordingBarTests {
    private func state(recording: Bool = false, transcribing: Bool = false, problem: String? = nil,
                       notice: String? = nil, deleted: String? = nil, keyboard: Double? = nil) -> RecordingBarState {
        RecordingBarState(isRecording: recording, isTranscribing: transcribing, seconds: 14, problem: problem, notice: notice,
                          deleted: deleted, keyboardSeconds: keyboard)
    }

    @Test func showsTheMostUrgentThing() {
        #expect(state() == .hidden)
        #expect(state(notice: "n") == .notice("n"))
        #expect(state(problem: "p", notice: "n") == .problem("p"))
        // Undo is only offered for a few seconds, so it goes before a notice that waits.
        #expect(state(notice: "n", deleted: "d") == .deleted("d"))
        #expect(state(problem: "p", deleted: "d") == .deleted("d"))
        #expect(state(transcribing: true, problem: "p") == .transcribing)
        // Cancel and Done must never be hidden by an older message.
        #expect(state(recording: true, problem: "p", notice: "n") == .recording(seconds: 14))
        // Nor Stop for a keyboard that still listens.
        #expect(state(transcribing: true, problem: "p", deleted: "d", keyboard: 5) == .keyboard(seconds: 5))
    }

    @Test func retryBelongsToTheRecordingThatFailed() {
        var failed = HistoryItem(id: "a", source: .iPhoneNote, state: .failedRetryable, audioRelPath: "a.wav")
        let other = HistoryItem(id: "b", source: .iPhoneNote, state: .failedRetryable, audioRelPath: "b.wav")
        var messages = RecordingMessages()
        #expect(messages.retryID(in: [other, failed]) == nil)
        messages.showProblem("Could not reach the service.", recordingID: "a")
        #expect(messages.retryID(in: [other, failed]) == "a")
        failed.state = .delivered
        #expect(messages.retryID(in: [other, failed]) == nil)
        messages.showProblem("Allow the microphone")
        #expect(messages.retryID(in: [other]) == nil)
    }

    @Test func aLateRetryLeavesANewerMessageAlone() {
        // Both notes failed for the same reason, so the words alone cannot tell them apart.
        let offline = "Could not reach the service."
        for reason in [nil, "Still offline."] {
            var messages = RecordingMessages()
            messages.showProblem(offline, recordingID: "old")
            messages.clear() // A new note starts while the old one is tried again.
            messages.showProblem(offline, recordingID: "new")
            messages.showNotice(RecordingMessages.cancelled, recordingID: "newest")
            let before = messages
            messages.retried("old", stillFailing: reason)
            #expect(messages == before)

            messages.retried("new", stillFailing: reason)
            #expect(messages.problem?.text == reason)
            #expect(messages.notice == before.notice)
        }
    }

    @Test func closingAProblemShowsTheNoticeBehindIt() {
        var messages = RecordingMessages()
        messages.showNotice(RecordingMessages.cancelled, recordingID: "new")
        messages.showProblem("Could not reach the service.", recordingID: "old")
        messages.dismiss()
        #expect(messages.problem == nil)
        #expect(messages.notice?.recordingID == "new")
        messages.dismiss()
        #expect(messages == RecordingMessages())
    }

    @Test func whyARecordingEndedStaysBesideWhatWasLeftOut() throws {
        var messages = RecordingMessages()
        let reason = try #require(RecordingPolicy.EndReason.interrupted.notice)
        messages.showNotice(reason, recordingID: "note")
        messages.showNotice("12 distant words left out.", recordingID: "note")
        #expect(messages.notice?.text == reason + "\n12 distant words left out.")
        messages.showNotice("3 distant words left out.", recordingID: "next")
        #expect(messages.notice?.text == "3 distant words left out.", "Another recording starts again")
        messages.showNotice("12 distant words left out.", after: reason, recordingID: "note")
        #expect(messages.notice?.text == reason + "\n12 distant words left out.", "The reason comes back after another recording")
        messages.retrying("note")
        messages.showNotice("Your words are in a new note.", recordingID: "note")
        messages.retried("note", stillFailing: nil)
        #expect(messages.notice?.text == "Your words are in a new note.", "What the new try says stays")
        messages.showNotice("One.")
        messages.showNotice("Two.")
        #expect(messages.notice?.text == "Two.", "About no recording")
    }

    @Test func timerCountsMinutes() {
        #expect(RecordingBarState.timer(0) == "0:00")
        #expect(RecordingBarState.timer(74.9) == "1:14")
        #expect(RecordingBarState.timer(1200) == "20:00")
    }
}
