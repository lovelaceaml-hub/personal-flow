import Foundation
import PersonalFlowContracts
import Testing
@testable import AppCore

@Suite("Recording bar")
struct RecordingBarTests {
    private func state(recording: Bool = false, transcribing: Bool = false, problem: String? = nil,
                       notice: String? = nil) -> RecordingBarState {
        RecordingBarState(isRecording: recording, isTranscribing: transcribing, seconds: 14, problem: problem, notice: notice)
    }

    @Test func showsTheMostUrgentThing() {
        #expect(state() == .hidden)
        #expect(state(notice: "n") == .notice("n"))
        #expect(state(problem: "p", notice: "n") == .problem("p"))
        #expect(state(transcribing: true, problem: "p") == .transcribing)
        // Cancel and Done must never be hidden by an older message.
        #expect(state(recording: true, problem: "p", notice: "n") == .recording(seconds: 14))
    }

    @Test func retryBelongsToTheRecordingThatFailed() {
        var failed = HistoryItem(source: .iPhoneNote, state: .failedRetryable, audioRelPath: "a.wav")
        failed.errorMessage = "Could not reach the service."
        var other = HistoryItem(source: .iPhoneNote, state: .failedRetryable, audioRelPath: "b.wav")
        other.errorMessage = "Something else"
        #expect(RecordingBarState.retryID(for: "Could not reach the service.", in: [other, failed]) == failed.id)
        #expect(RecordingBarState.retryID(for: "Allow the microphone", in: [other, failed]) == nil)
        failed.state = .delivered
        #expect(RecordingBarState.retryID(for: "Could not reach the service.", in: [failed]) == nil)
    }

    @Test func timerCountsMinutes() {
        #expect(RecordingBarState.timer(0) == "0:00")
        #expect(RecordingBarState.timer(74.9) == "1:14")
        #expect(RecordingBarState.timer(1200) == "20:00")
    }
}
