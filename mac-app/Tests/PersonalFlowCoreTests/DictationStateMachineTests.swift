import Foundation
import Testing
import struct PersonalFlowContracts.CloudError
@testable import PersonalFlowCore

private let fixedID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
private let otherID = UUID(uuidString: "99999999-8888-7777-6666-555555555555")!

private func makeMachine(
    holdThreshold: TimeInterval = 0.25,
    tapWindow: TimeInterval = 0.40,
    maxSeconds: TimeInterval = 240,
    permissions: PermissionState = .unknown
) -> DictationStateMachine {
    DictationStateMachine(
        timing: DictationTiming(
            holdThreshold: holdThreshold, tapWindow: tapWindow, maxRecordingSeconds: maxSeconds
        ),
        permissions: permissions,
        makeRequestID: { fixedID }
    )
}

private func okResponse(requestID: UUID = fixedID, text: String = "Hello there.") -> DictateResponse {
    DictateResponse(requestID: requestID, text: text, rawText: "hello there", polished: true)
}

private let serviceError = DictationError(
    code: .asrFailure, message: "Transcription failed.", requestID: fixedID,
    retryable: true
)

@Suite("Hold mode")
struct HoldModeTests {

    @Test("hold, speak, release → record then finalize then submit then paste")
    func happyPath() {
        var machine = makeMachine()

        let down = machine.handle(.hotkeyDown(at: 100.0))
        #expect(down == [
            .startRecording(requestID: fixedID),
            .armMaxDuration(requestID: fixedID, deadline: 340.0)
        ])
        #expect(machine.state == .recording(requestID: fixedID, mode: .hold, awaitingSecondTap: false))

        // Released well past the 250 ms hold threshold.
        let up = machine.handle(.hotkeyUp(at: 102.0))
        #expect(up == [.finalizeRecording(requestID: fixedID)])
        #expect(machine.state == .finalizing(requestID: fixedID))

        // The POST is only issued once the wav is closed — capture-to-disk FIRST.
        let ready = machine.handle(.audioReady(requestID: fixedID, at: 102.1))
        #expect(ready == [.submit(requestID: fixedID)])
        #expect(machine.state == .transcribing(requestID: fixedID))

        let answered = machine.handle(.responseReceived(requestID: fixedID, response: okResponse(), at: 102.7))
        #expect(answered == [
            .paste(requestID: fixedID, text: "Hello there.")
        ])
        #expect(machine.state == .idle)
        #expect(machine.lastDictation?.text == "Hello there.")
    }

    @Test("a keyboard shortcut discards the modifier hold")
    func shortcutDoesNotDictate() {
        var machine = makeMachine()
        machine.handle(.hotkeyDown(at: 0))
        #expect(machine.handle(.triggerUsedInShortcut(at: 0.3)) == [.deleteRecording(requestID: fixedID)])
        #expect(machine.handle(.hotkeyUp(at: 1)).isEmpty)
        #expect(machine.state == .idle)
    }

    @Test("a key brushed in the middle of a long dictation keeps every word")
    func strayKeyKeepsDictation() {
        var machine = makeMachine()
        machine.handle(.hotkeyDown(at: 0))
        #expect(machine.handle(.triggerUsedInShortcut(at: 30)).isEmpty)
        #expect(machine.handle(.hotkeyUp(at: 31)) == [.finalizeRecording(requestID: fixedID)])
    }

    @Test("submit never precedes the closed file")
    func submitRequiresAudioReady() {
        var machine = makeMachine()
        machine.handle(.hotkeyDown(at: 0))
        let effects = machine.handle(.hotkeyUp(at: 1))
        #expect(effects.contains(.submit(requestID: fixedID)) == false)
        #expect(effects == [.finalizeRecording(requestID: fixedID)])
    }

    @Test("a response for a dictation that is still recording is ignored")
    func responseBeforeSubmitIsIgnored() {
        var machine = makeMachine()
        machine.handle(.hotkeyDown(at: 0))
        let effects = machine.handle(.responseReceived(requestID: fixedID, response: okResponse(), at: 0.5))
        #expect(effects.isEmpty)
        #expect(machine.state == .recording(requestID: fixedID, mode: .hold, awaitingSecondTap: false))
    }
}

@Suite("Hands-free toggle mode")
struct HandsFreeTests {

    @Test("tap-tap starts hands-free and the key can be released")
    func tapTapStarts() {
        var machine = makeMachine()

        machine.handle(.hotkeyDown(at: 10.00))
        let firstUp = machine.handle(.hotkeyUp(at: 10.08)) // 80 ms — a tap
        #expect(firstUp == [.armTapWindow(requestID: fixedID, deadline: 10.48)])
        #expect(machine.state == .recording(requestID: fixedID, mode: .hold, awaitingSecondTap: true))

        let secondDown = machine.handle(.hotkeyDown(at: 10.20)) // inside the 400 ms window
        #expect(secondDown == [.modeEngaged(requestID: fixedID, mode: .handsFree)])
        #expect(machine.state == .recording(requestID: fixedID, mode: .handsFree, awaitingSecondTap: false))

        // The second tap's release must NOT stop the recording.
        #expect(machine.handle(.hotkeyUp(at: 10.27)).isEmpty)
        #expect(machine.state == .recording(requestID: fixedID, mode: .handsFree, awaitingSecondTap: false))

        // The tap window timer fires late; hands-free is already engaged, so it does nothing.
        #expect(machine.handle(.tapWindowExpired(requestID: fixedID, at: 10.48)).isEmpty)
        #expect(machine.state == .recording(requestID: fixedID, mode: .handsFree, awaitingSecondTap: false))
    }

    @Test("recording is continuous across the tap-tap — the same request id throughout")
    func oneContinuousRecording() {
        var machine = makeMachine()
        let start = machine.handle(.hotkeyDown(at: 0))
        machine.handle(.hotkeyUp(at: 0.05))
        machine.handle(.hotkeyDown(at: 0.15))
        // Only ONE startRecording was ever emitted: nothing said during the gesture is lost.
        #expect(start.filter { if case .startRecording = $0 { return true } else { return false } }.count == 1)
        #expect(machine.currentRequestID == fixedID)
    }

    @Test("a later single tap stops hands-free and submits")
    func singleTapStops() {
        var machine = makeMachine()
        machine.handle(.hotkeyDown(at: 0))
        machine.handle(.hotkeyUp(at: 0.05))
        machine.handle(.hotkeyDown(at: 0.15))
        machine.handle(.hotkeyUp(at: 0.20))

        // 30 seconds of hands-free dictation later:
        let stop = machine.handle(.hotkeyDown(at: 30.0))
        #expect(stop == [.finalizeRecording(requestID: fixedID)])
        #expect(machine.state == .finalizing(requestID: fixedID))
        #expect(machine.handle(.hotkeyUp(at: 30.05)).isEmpty) // the stop tap's release
        #expect(machine.state == .finalizing(requestID: fixedID))
    }

    @Test("one stray tap with no second tap discards the recording silently")
    func strayTapDiscards() {
        var machine = makeMachine()
        machine.handle(.hotkeyDown(at: 0))
        machine.handle(.hotkeyUp(at: 0.05))

        let expired = machine.handle(.tapWindowExpired(requestID: fixedID, at: 0.45))
        #expect(expired == [.deleteRecording(requestID: fixedID)])
        #expect(machine.state == .idle)
        // Nothing was submitted and nothing was pasted: 50 ms of room tone is not a dictation.
        #expect(expired.contains { if case .submit = $0 { return true } else { return false } } == false)
    }

    @Test("the hold threshold is the only thing separating a hold from a tap")
    func thresholdBoundary() {
        var holding = makeMachine(holdThreshold: 0.25)
        holding.handle(.hotkeyDown(at: 0))
        #expect(holding.handle(.hotkeyUp(at: 0.25)) == [.finalizeRecording(requestID: fixedID)])

        var tapping = makeMachine(holdThreshold: 0.25)
        tapping.handle(.hotkeyDown(at: 0))
        #expect(tapping.handle(.hotkeyUp(at: 0.249)) == [.armTapWindow(requestID: fixedID, deadline: 0.649)])
    }

    @Test("a second tap arriving after the window is a fresh gesture, not hands-free")
    func lateSecondTapDoesNotEngage() {
        var machine = makeMachine()
        machine.handle(.hotkeyDown(at: 0))
        machine.handle(.hotkeyUp(at: 0.05))
        machine.handle(.tapWindowExpired(requestID: fixedID, at: 0.45)) // discarded
        #expect(machine.state == .idle)

        let effects = machine.handle(.hotkeyDown(at: 0.60))
        #expect(effects.contains(.startRecording(requestID: fixedID)))
        #expect(machine.state == .recording(requestID: fixedID, mode: .hold, awaitingSecondTap: false))
    }
}

@Suite("Cancel, stale results and errors")
struct CancelAndErrorTests {

    @Test("Esc soon after starting throws the audio away and pastes nothing")
    func escCancelsRecording() {
        var machine = makeMachine()
        machine.handle(.hotkeyDown(at: 0))
        let effects = machine.handle(.escPressed(at: 1))
        #expect(effects == [.deleteRecording(requestID: fixedID)])
        #expect(machine.state == .idle)

        // Releasing the still-held hotkey afterwards must not resurrect the dictation.
        #expect(machine.handle(.hotkeyUp(at: 1.5)).isEmpty)
        #expect(machine.state == .idle)
    }

    @Test("Esc during a longer recording keeps it", arguments: [InputMode.hold, .handsFree])
    func escKeepsLongerRecording(mode: InputMode) {
        for (length, expected) in [(2.9, DictationEffect.deleteRecording(requestID: fixedID)),
                                   (3.0, .keepRecording(requestID: fixedID)),
                                   (200, .keepRecording(requestID: fixedID))] {
            var machine = makeMachine()
            machine.handle(.hotkeyDown(at: 10))
            if mode == .handsFree {
                machine.handle(.hotkeyUp(at: 10.1))
                machine.handle(.hotkeyDown(at: 10.3))
                machine.handle(.hotkeyUp(at: 10.4))
            }
            #expect(machine.handle(.escPressed(at: 10 + length)) == [expected])
            #expect(machine.state == .idle)
        }
    }

    @Test("Esc in a Quick Note, or while its file is closing, keeps the note too")
    func escKeepsQuickNote() {
        var machine = makeMachine()
        machine.handle(.quickNoteRequested(at: 10))
        #expect(machine.handle(.escPressed(at: 15)) == [.keepRecording(requestID: fixedID)])

        machine.handle(.quickNoteRequested(at: 20))
        machine.handle(.stopRequested(at: 30))
        #expect(machine.handle(.escPressed(at: 30.1)) == [.keepRecording(requestID: fixedID)])
    }

    @Test("Esc mid-flight keeps the recording, and a late answer is DISCARDED")
    func escCancelsInFlightAndRejectsStaleResult() {
        var machine = makeMachine()
        machine.handle(.hotkeyDown(at: 0))
        machine.handle(.hotkeyUp(at: 1))
        machine.handle(.audioReady(requestID: fixedID, at: 1.1))

        let cancel = machine.handle(.escPressed(at: 1.2))
        #expect(cancel == [.keepRecording(requestID: fixedID)])
        #expect(machine.state == .idle)

        // The service answers anyway. Nothing may be pasted.
        let late = machine.handle(.responseReceived(requestID: fixedID, response: okResponse(), at: 2.0))
        #expect(late.isEmpty)
        #expect(machine.state == .idle)
        #expect(machine.lastDictation == nil)
    }

    @Test("a response for a different request id is discarded")
    func staleRequestIDIsDiscarded() {
        var machine = makeMachine()
        machine.handle(.hotkeyDown(at: 0))
        machine.handle(.hotkeyUp(at: 1))
        machine.handle(.audioReady(requestID: fixedID, at: 1.1))

        let stale = machine.handle(.responseReceived(requestID: otherID, response: okResponse(requestID: otherID), at: 1.5))
        #expect(stale.isEmpty)
        #expect(machine.state == .transcribing(requestID: fixedID))
    }

    @Test("a response whose BODY echoes a different id errors instead of pasting")
    func mismatchedEchoIsAnError() {
        var machine = makeMachine()
        machine.handle(.hotkeyDown(at: 0))
        machine.handle(.hotkeyUp(at: 1))
        machine.handle(.audioReady(requestID: fixedID, at: 1.1))

        let effects = machine.handle(
            .responseReceived(requestID: fixedID, response: okResponse(requestID: otherID), at: 1.5)
        )
        #expect(effects.count == 1)
        #expect(effects.contains { if case .paste = $0 { return true } else { return false } } == false)
        guard case .error(let error) = machine.state else {
            Issue.record("expected an error state, got \(machine.state)")
            return
        }
        #expect(error.code == .staleRequest)
    }

    @Test("a failed request is terminal, keeps the audio, and never pastes")
    func failureIsTerminal() {
        var machine = makeMachine()
        machine.handle(.hotkeyDown(at: 0))
        machine.handle(.hotkeyUp(at: 1))
        machine.handle(.audioReady(requestID: fixedID, at: 1.1))

        let effects = machine.handle(.requestFailed(requestID: fixedID, error: serviceError, at: 3.0))
        #expect(effects == [.presentError(serviceError)])
        #expect(machine.state == .error(serviceError))
        // The wav is NOT deleted — that is what makes Retry possible.
        #expect(effects.contains(.deleteRecording(requestID: fixedID)) == false)
        #expect(machine.retryableRequestID == fixedID)

        // Esc does not clear an error: it is pressed for a hundred other reasons and would
        // hide the one message explaining the failure.
        #expect(machine.handle(.escPressed(at: 3.5)).isEmpty)
        #expect(machine.state == .error(serviceError))

        // Retry re-POSTs the audio that is still on disk.
        #expect(machine.handle(.retryRequested(at: 4.0)) == [.submit(requestID: fixedID)])
        #expect(machine.state == .transcribing(requestID: fixedID))
    }

    @Test("a hard timeout behaves exactly like any other failure — error, no paste")
    func timeoutNeverPastes() {
        var machine = makeMachine()
        machine.handle(.hotkeyDown(at: 0))
        machine.handle(.hotkeyUp(at: 1))
        machine.handle(.audioReady(requestID: fixedID, at: 1.1))

        let cause = CloudError(code: "busy_timeout", message: "Request timed out", retryable: true)
        let timeout = DictationError.processingFailure(cause, requestID: fixedID)
        let effects = machine.handle(.requestFailed(requestID: fixedID, error: timeout, at: 31.0))
        #expect(effects == [.presentError(timeout)])
        #expect(effects.contains { if case .paste = $0 { return true } else { return false } } == false)
        #expect(machine.menuStatus == .error(.busyTimeout))
    }

    @Test("a malformed response body errors and keeps the audio for retry")
    func malformedResponseIsAnError() {
        var machine = makeMachine()
        machine.handle(.hotkeyDown(at: 0))
        machine.handle(.hotkeyUp(at: 1))
        machine.handle(.audioReady(requestID: fixedID, at: 1.1))

        let cause = CloudError(code: "invalid_response", message: "Invalid response", retryable: true)
        let malformed = DictationError.processingFailure(cause, requestID: fixedID)
        machine.handle(.requestFailed(requestID: fixedID, error: malformed, at: 2.0))
        #expect(machine.state == .error(malformed))
        #expect(machine.retryableRequestID == fixedID)
    }

    @Test func providerRejectionKeepsItsIdentityAndDoesNotOfferRetry() {
        let cause = CloudError(code: "unauthorized", message: "Check credentials", retryable: false)
        let failure = DictationError.processingFailure(cause, requestID: fixedID)
        #expect(failure.code.rawValue == cause.code)
        #expect(failure.message == cause.message)
        #expect(failure.requestID == fixedID)
        #expect(!failure.retryable)
        var machine = makeMachine()
        machine.handle(.hotkeyDown(at: 0))
        machine.handle(.hotkeyUp(at: 1))
        machine.handle(.audioReady(requestID: fixedID, at: 1.1))
        machine.handle(.requestFailed(requestID: fixedID, error: failure, at: 2))
        #expect(machine.retryableRequestID == nil)
        #expect(machine.menuStatus == .error(failure.code))
    }

    @Test("starting the next dictation clears a stale error")
    func newDictationClearsError() {
        var machine = makeMachine()
        machine.handle(.hotkeyDown(at: 0))
        machine.handle(.hotkeyUp(at: 1))
        machine.handle(.audioReady(requestID: fixedID, at: 1.1))
        machine.handle(.requestFailed(requestID: fixedID, error: serviceError, at: 2.0))

        let effects = machine.handle(.hotkeyDown(at: 5.0))
        #expect(effects.contains(.startRecording(requestID: fixedID)))
        #expect(machine.state == .recording(requestID: fixedID, mode: .hold, awaitingSecondTap: false))
    }

    private func failAudio(_ machine: inout DictationStateMachine, retryable: Bool) -> [DictationEffect] {
        machine.handle(.hotkeyDown(at: 0))
        machine.handle(.hotkeyUp(at: 1))
        return machine.handle(.audioFailed(requestID: fixedID, error: DictationError(
            code: .audioCorrupt, message: "The microphone disconnected.", requestID: fixedID, retryable: retryable
        ), at: 1.2))
    }

    @Test("an empty capture is deleted and offers no retry")
    func emptyAudioIsDeleted() {
        var machine = makeMachine()
        let effects = failAudio(&machine, retryable: false)
        #expect(effects.first == .deleteRecording(requestID: fixedID))
        #expect(effects.count == 2)
        #expect(machine.retryableRequestID == nil)
        #expect(machine.handle(.retryRequested(at: 2)) == [.notify("There is no saved recording to retry.")])
    }

    @Test("a capture that broke partway is kept, and only sent when he asks")
    func partialAudioIsKept() {
        var machine = makeMachine()
        let effects = failAudio(&machine, retryable: true)
        #expect(effects.count == 1)
        #expect(!effects.contains(.deleteRecording(requestID: fixedID)))
        #expect(!effects.contains(.submit(requestID: fixedID)))
        #expect(machine.handle(.retryRequested(at: 2)) == [.submit(requestID: fixedID)])
        #expect(machine.handle(.retryRequested(at: 3)) == [.notify("Still finishing the last dictation.")])
    }

    @Test("audio finishing after a cancel is deleted, not submitted")
    func lateAudioAfterCancelIsDeleted() {
        var machine = makeMachine()
        machine.handle(.hotkeyDown(at: 0))
        machine.handle(.hotkeyUp(at: 1))
        machine.handle(.escPressed(at: 1.05))

        let late = machine.handle(.audioReady(requestID: fixedID, at: 1.2))
        #expect(late == [.deleteRecording(requestID: fixedID)])
        #expect(machine.state == .idle)
    }
}

@Suite("Limits, permissions and menu actions")
struct LimitsAndMenuTests {

    @Test("the max-audio cap auto-stops honestly and still submits what was said")
    func maxDurationAutoStops() {
        var machine = makeMachine(maxSeconds: 240)
        machine.handle(.hotkeyDown(at: 0))

        let effects = machine.handle(.maxDurationReached(requestID: fixedID, at: 240))
        #expect(effects == [
            .finalizeRecording(requestID: fixedID),
            .notify("Reached the 4-minute limit. Sending what was recorded.")
        ])
        #expect(machine.state == .finalizing(requestID: fixedID))
        // The hotkey is still physically down; its release must not do anything.
        #expect(machine.handle(.hotkeyUp(at: 241)).isEmpty)
        #expect(machine.state == .finalizing(requestID: fixedID))
    }

    @Test("a max-duration timer for an old request is ignored")
    func staleMaxDurationIgnored() {
        var machine = makeMachine()
        machine.handle(.hotkeyDown(at: 0))
        #expect(machine.handle(.maxDurationReached(requestID: otherID, at: 240)).isEmpty)
        #expect(machine.state == .recording(requestID: fixedID, mode: .hold, awaitingSecondTap: false))
    }

    @Test("without microphone permission nothing records and the menu says why")
    func missingMicrophone() {
        var machine = makeMachine(
            permissions: PermissionState(microphoneGranted: false, accessibilityGranted: true)
        )
        #expect(machine.menuStatus == .needsPermission(.microphone))

        let effects = machine.handle(.hotkeyDown(at: 0))
        #expect(effects.count == 1)
        #expect(effects.contains { if case .startRecording = $0 { return true } else { return false } } == false)
        guard case .error(let error) = machine.state else {
            Issue.record("expected an error state")
            return
        }
        #expect(error.code == .microphoneDenied)
    }

    @Test("without Accessibility the app says that instead")
    func missingAccessibility() {
        var machine = makeMachine(
            permissions: PermissionState(microphoneGranted: true, accessibilityGranted: false)
        )
        #expect(machine.menuStatus == .needsPermission(.accessibility))
        machine.handle(.hotkeyDown(at: 0))
        guard case .error(let error) = machine.state else {
            Issue.record("expected an error state")
            return
        }
        #expect(error.code == .accessibilityDenied)
    }

    @Test("granting permission at runtime unblocks dictation")
    func permissionsCanBeGranted() {
        var machine = makeMachine(
            permissions: PermissionState(microphoneGranted: false, accessibilityGranted: true)
        )
        machine.handle(.permissionsChanged(
            PermissionState(microphoneGranted: true, accessibilityGranted: true), at: 1
        ))
        #expect(machine.menuStatus == .idle)
        #expect(machine.handle(.hotkeyDown(at: 2)).contains(.startRecording(requestID: fixedID)))
    }

    @Test("paste-last replays the last successful dictation, and says so when there is none")
    func pasteLast() {
        var machine = makeMachine()
        #expect(machine.handle(.pasteLastRequested(at: 0)) == [.notify("No dictation to paste yet.")])

        machine.handle(.hotkeyDown(at: 1))
        machine.handle(.hotkeyUp(at: 2))
        machine.handle(.audioReady(requestID: fixedID, at: 2.1))
        machine.handle(.responseReceived(requestID: fixedID, response: okResponse(text: "Kept text."), at: 2.5))

        #expect(machine.handle(.pasteLastRequested(at: 3)) == [
            .pasteAgain(requestID: fixedID, text: "Kept text.")
        ])
    }

    @Test("paste-last still works after a relaunch, and never replaces a newer dictation")
    func pasteLastAfterRelaunch() {
        var machine = makeMachine()
        machine.restoreLast(.init(requestID: otherID, text: "From before.", polished: false))
        #expect(machine.handle(.pasteLastRequested(at: 1)) == [.pasteAgain(requestID: otherID, text: "From before.")])
        machine.restoreLast(.init(requestID: fixedID, text: "Older.", polished: false))
        #expect(machine.lastDictation?.requestID == otherID)
    }

    @Test("paste-last refuses to fire in the middle of a dictation")
    func pasteLastDuringDictation() {
        var machine = makeMachine()
        machine.handle(.hotkeyDown(at: 0))
        machine.handle(.hotkeyUp(at: 1))
        machine.handle(.audioReady(requestID: fixedID, at: 1.1))
        machine.handle(.responseReceived(requestID: fixedID, response: okResponse(), at: 1.5))

        machine.handle(.hotkeyDown(at: 2))
        #expect(machine.handle(.pasteLastRequested(at: 2.5)) == [.notify("Finish the current dictation first.")])
    }

    @Test("a second dictation started mid-flight is refused rather than losing the first")
    func rapidDoubleDictation() {
        var machine = makeMachine()
        machine.handle(.hotkeyDown(at: 0))
        machine.handle(.hotkeyUp(at: 1))
        machine.handle(.audioReady(requestID: fixedID, at: 1.1))

        let effects = machine.handle(.hotkeyDown(at: 1.2))
        #expect(effects == [.notify("Still finishing the last dictation.")])
        #expect(machine.state == .transcribing(requestID: fixedID))
    }

    @Test("menu status tracks the machine exactly")
    func menuStatusTracksState() {
        var machine = makeMachine()
        #expect(machine.menuStatus == .idle)
        machine.handle(.hotkeyDown(at: 0))
        #expect(machine.menuStatus == .recording(.hold))
        machine.handle(.hotkeyUp(at: 0.05))
        machine.handle(.hotkeyDown(at: 0.1))
        #expect(machine.menuStatus == .recording(.handsFree))
        machine.handle(.hotkeyUp(at: 0.15))
        machine.handle(.hotkeyDown(at: 5))
        #expect(machine.menuStatus == .working)
        machine.handle(.audioReady(requestID: fixedID, at: 5.1))
        #expect(machine.menuStatus == .working)
        machine.handle(.responseReceived(requestID: fixedID, response: okResponse(), at: 5.5))
        #expect(machine.menuStatus == .idle)
    }
}

@Suite("Double-tap detection for paste-last")
struct DoubleTapDetectorTests {

    /// It fires on the second key-UP, not the second key-DOWN. Key-down cannot tell a
    /// second TAP from the start of a HOLD, and "tap, then hold" is a natural way to reach
    /// for Command Mode — which used to paste the last dictation into his document AND
    /// cancel the command he was starting (found by review, 2026-08-06).

    @Test("two quick taps fire once, on the second release")
    func twoTapsFire() {
        var detector = DoubleTapDetector(holdThreshold: 0.25, window: 0.40)
        detector.keyDown(at: 0)
        #expect(detector.keyUp(at: 0.05) == false)
        detector.keyDown(at: 0.20)
        #expect(detector.keyUp(at: 0.25) == true)
        // A third tap must start a fresh pair, not fire again.
        detector.keyDown(at: 0.40)
        #expect(detector.keyUp(at: 0.45) == false)
    }

    @Test("a hold is never the first half of a double-tap, because Voice Edit owns the hold gesture")
    func holdDoesNotArm() {
        var detector = DoubleTapDetector(holdThreshold: 0.25, window: 0.40)
        detector.keyDown(at: 0)
        #expect(detector.keyUp(at: 2.0) == false) // a two-second hold
        detector.keyDown(at: 2.1)
        #expect(detector.keyUp(at: 2.15) == false)
    }

    @Test("TAP then HOLD is Command Mode, and pastes nothing")
    func tapThenHoldNeverPastes() {
        var detector = DoubleTapDetector(holdThreshold: 0.25, window: 0.40)
        detector.keyDown(at: 0)
        #expect(detector.keyUp(at: 0.05) == false)   // tap
        detector.keyDown(at: 0.20)                   // inside the window…
        #expect(detector.keyUp(at: 1.50) == false)   // …but held: Command Mode's gesture
        // And that hold must not leave a half-pair armed for the next press either.
        detector.keyDown(at: 1.60)
        #expect(detector.keyUp(at: 1.65) == false)
    }

    @Test("a slow second tap does not fire")
    func slowSecondTap() {
        var detector = DoubleTapDetector(holdThreshold: 0.25, window: 0.40)
        detector.keyDown(at: 0)
        #expect(detector.keyUp(at: 0.05) == false)
        detector.keyDown(at: 0.60)
        #expect(detector.keyUp(at: 0.65) == false)
    }
}

@Suite("Quick Note")
struct QuickNoteStartTests {
    @Test func startsHandsFreeWithoutSimulatedKeys() {
        var machine = makeMachine()
        let effects = machine.handle(.quickNoteRequested(at: 10))
        #expect(effects == [
            .startRecording(requestID: fixedID),
            .armMaxDuration(requestID: fixedID, deadline: 250),
            .modeEngaged(requestID: fixedID, mode: .handsFree)
        ])
        #expect(machine.handle(.quickNoteRequested(at: 11)).isEmpty)
        #expect(machine.handle(.stopRequested(at: 12)) == [.finalizeRecording(requestID: fixedID)])
    }

    @Test func cancelledNoteNeverRestarts() {
        var machine = makeMachine()
        machine.handle(.quickNoteRequested(at: 10))
        #expect(machine.handle(.escPressed(at: 10.01)) == [.deleteRecording(requestID: fixedID)])
        #expect(machine.handle(.tapWindowExpired(requestID: fixedID, at: 11)).isEmpty)
        #expect(machine.state == .idle)
    }
}

@Suite("Event tap")
struct HotkeyTapTests {
    @Test func recoversFromEveryWayTheTapDies() {
        #expect(HotkeyTap.action(granted: true, hasTap: false, enabled: false) == .start)
        #expect(HotkeyTap.action(granted: true, hasTap: true, enabled: false) == .restart)
        #expect(HotkeyTap.action(granted: true, hasTap: true, enabled: true) == .none)
        #expect(HotkeyTap.action(granted: false, hasTap: true, enabled: true) == .stop)
        #expect(HotkeyTap.action(granted: false, hasTap: false, enabled: false) == .none)
    }

    @Test func eventsAreTimedByWhenTheyHappened() {
        let ticks = 125.0 / 3.0
        // Delivered 0.4 s late: in nanoseconds, then in clock ticks.
        #expect(abs(HotkeyTap.eventTime(raw: 99_600_000_000, ticksToNanoseconds: ticks, now: 100) - 99.6) < 0.001)
        #expect(abs(HotkeyTap.eventTime(raw: UInt64(99.6e9 / ticks), ticksToNanoseconds: ticks, now: 100) - 99.6) < 0.001)
        #expect(HotkeyTap.eventTime(raw: 0, ticksToNanoseconds: ticks, now: 100) == 100)
        #expect(HotkeyTap.eventTime(raw: 500_000_000_000, ticksToNanoseconds: 1, now: 100) == 100)
    }
}
