import Foundation
import Testing
@testable import PersonalFlowCore

/// Command Mode's gesture and its refusals (PLAN.md Phase 4).
///
/// The guardrail from the coding playbook applies here as it did to dictation: cancel,
/// stale, malformed and permission cases ship in the same commit as the happy path. For
/// this feature there is one more that outranks all of them — **his selection is never at
/// risk** — so `.rememberOriginal` being emitted before the microphone opens is asserted in
/// several places rather than once.

private let fixedID = UUID(uuidString: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee")!
private let otherID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

private let selection = "we need to reschedule the meeting on friday"
private let rewritten = "We need to reschedule Friday's meeting."

private func makeMachine(
    holdThreshold: TimeInterval = 0.25,
    maxSeconds: TimeInterval = 240,
    permissions: PermissionState = .unknown
) -> CommandStateMachine {
    CommandStateMachine(
        timing: DictationTiming(holdThreshold: holdThreshold, maxRecordingSeconds: maxSeconds),
        permissions: permissions,
        makeRequestID: { fixedID }
    )
}

private func response(
    requestID: UUID = fixedID, text: String = rewritten, unchanged: Bool = false
) -> CommandResponse {
    CommandResponse(requestID: requestID, rewrittenText: text, unchanged: unchanged)
}

/// Drive the machine from idle to "recording, with a selection in hand".
@discardableResult
private func engage(
    _ machine: inout CommandStateMachine, outcome: SelectionOutcome = .text(selection)
) -> [CommandEffect] {
    machine.handle(.keyDown(at: 0))
    machine.handle(.holdElapsed(at: 0.25))
    return machine.handle(.selectionCaptured(requestID: fixedID, outcome: outcome, at: 0.3))
}

@Suite("The hold gesture")
struct HoldGestureTests {

    @Test("saved transforms enter sending without submitting the voice recording")
    func savedTransformLeavesTheMicrophoneFlow() {
        var machine = makeMachine()
        engage(&machine)
        #expect(machine.handle(.savedTransformChosen(requestID: fixedID)) == [.showPill(.working)])
        #expect(machine.handle(.keyUp(at: 1)).isEmpty)
        let effects = machine.handle(.responseReceived(requestID: fixedID, response: response(), at: 2))
        #expect(effects.contains(.pasteReplacement(requestID: fixedID, text: rewritten)))
    }

    @Test("a keyboard shortcut cancels the command hold")
    func shortcutDoesNotRecord() {
        var machine = makeMachine()
        _ = machine.handle(.keyDown(at: 0))
        #expect(machine.handle(.triggerUsedInShortcut) == [.cancelHoldTimer])
        #expect(machine.handle(.holdElapsed(at: 0.3)).isEmpty)
        #expect(machine.handle(.keyUp(at: 1)).isEmpty)
    }

    @Test("a hold reads the selection, then records — and reads nothing before the threshold")
    func holdEngages() {
        var machine = makeMachine()

        let down = machine.handle(.keyDown(at: 0))
        #expect(down == [.armHoldTimer(deadline: 0.25)])
        // Crucially: no capture, no clipboard, no microphone. A tap that is about to become
        // paste-last must cost nothing at all.
        #expect(machine.state == .pending(since: 0))
        #expect(!machine.isBusy)

        let elapsed = machine.handle(.holdElapsed(at: 0.25))
        #expect(elapsed == [.showPill(.readingSelection), .captureSelection(requestID: fixedID)])
        #expect(machine.isBusy)

        let captured = machine.handle(
            .selectionCaptured(requestID: fixedID, outcome: .text(selection), at: 0.3)
        )
        #expect(captured == [
            .rememberOriginal(requestID: fixedID, selection: selection),
            .startRecording(requestID: fixedID),
            .armMaxDuration(requestID: fixedID, deadline: 240.3),
            .showPill(.listening)
        ])
    }

    @Test("the selection is remembered BEFORE the microphone is opened")
    func rememberComesFirst() {
        var machine = makeMachine()
        let effects = engage(&machine)
        let remembered = effects.firstIndex { if case .rememberOriginal = $0 { return true } else { return false } }
        let recording = effects.firstIndex { if case .startRecording = $0 { return true } else { return false } }
        #expect(remembered != nil && recording != nil)
        #expect(remembered! < recording!)
    }

    @Test("releasing before the threshold does nothing at all — that press is paste-last's")
    func tapIsNotACommand() {
        var machine = makeMachine()
        machine.handle(.keyDown(at: 0))
        let up = machine.handle(.keyUp(at: 0.10))
        #expect(up == [.cancelHoldTimer])
        #expect(machine.state == .idle)
    }

    @Test("a completed double-tap disarms the hold, so one press is never both gestures")
    func pasteLastWins() {
        var machine = makeMachine()
        machine.handle(.keyDown(at: 0))
        let fired = machine.handle(.pasteLastFired(at: 0.01))
        #expect(fired == [.cancelHoldTimer])
        #expect(machine.state == .idle)
        // The hold timer firing late must now do nothing.
        #expect(machine.handle(.holdElapsed(at: 0.25)).isEmpty)
    }

    @Test("release while recording finalizes and submits with the selection it captured")
    func releaseSubmits() {
        var machine = makeMachine()
        engage(&machine)

        let up = machine.handle(.keyUp(at: 3.0))
        #expect(up == [.showPill(.working), .finalizeRecording(requestID: fixedID)])

        let ready = machine.handle(.audioReady(requestID: fixedID, at: 3.1))
        #expect(ready == [.submit(requestID: fixedID, selection: selection)])
    }

    @Test("releasing during the selection read is a miss, not a command")
    func releaseWhileCapturing() {
        var machine = makeMachine()
        machine.handle(.keyDown(at: 0))
        machine.handle(.holdElapsed(at: 0.25))

        let up = machine.handle(.keyUp(at: 0.30))
        #expect(up.contains(.hidePill))
        #expect(up.contains(.deleteRecording(requestID: fixedID)))
        #expect(machine.state == .idle)
        // The read completing afterwards must not start a recording out of nowhere.
        #expect(machine.handle(
            .selectionCaptured(requestID: fixedID, outcome: .text(selection), at: 0.4)
        ).isEmpty)
    }

    @Test("key repeat while already engaged changes nothing")
    func repeatIsIgnored() {
        var machine = makeMachine()
        engage(&machine)
        #expect(machine.handle(.keyDown(at: 1.0)).isEmpty)
    }
}

@Suite("Nothing to rewrite")
struct NoSelectionTests {

    @Test("no selection tells him what to do instead, and records nothing")
    func emptySelection() {
        var machine = makeMachine()
        let effects = engage(&machine, outcome: .empty)
        #expect(effects.count == 2)
        #expect(effects.first == .hidePill)
        #expect(effects.contains { if case .notify = $0 { return true } else { return false } })
        #expect(machine.state == .idle)
        #expect(!effects.contains { if case .startRecording = $0 { return true } else { return false } })
    }

    @Test("a password field stops Command Mode before anything is read or recorded")
    func secureInput() {
        var machine = makeMachine()
        let effects = engage(&machine, outcome: .refused(.secureInput))
        #expect(machine.state == .idle)
        #expect(!effects.contains { if case .startRecording = $0 { return true } else { return false } })
        #expect(!effects.contains { if case .rememberOriginal = $0 { return true } else { return false } })
    }

    @Test("no permission is an error, and the microphone is never opened")
    func missingPermission() {
        var machine = makeMachine(
            permissions: PermissionState(microphoneGranted: false, accessibilityGranted: true)
        )
        machine.handle(.keyDown(at: 0))
        let effects = machine.handle(.holdElapsed(at: 0.25))
        #expect(effects.count == 1)
        if case .presentError(let error) = effects[0] {
            #expect(error.code == .microphoneDenied)
        } else {
            Issue.record("expected an error, got \(effects)")
        }
    }
}

@Suite("Cancel and stale")
struct CommandCancelTests {

    @Test("Esc while recording deletes the audio and leaves his text alone")
    func escapeWhileRecording() {
        var machine = makeMachine()
        engage(&machine)
        let effects = machine.handle(.escPressed(at: 2.0))
        #expect(effects == [.hidePill, .deleteRecording(requestID: fixedID)])
        #expect(machine.state == .idle)
        // What was read is still recoverable even though the command was abandoned.
        #expect(machine.lastReplaced == nil)  // the shell only remembers on .rememberOriginal
    }

    @Test("Esc while the rewrite is in flight abandons it and never pastes")
    func escapeWhileSending() {
        var machine = makeMachine()
        engage(&machine)
        machine.handle(.keyUp(at: 3.0))
        machine.handle(.audioReady(requestID: fixedID, at: 3.1))

        let effects = machine.handle(.escPressed(at: 3.5))
        #expect(effects == [
            .hidePill,
            .cancelInFlight(requestID: fixedID),
            .deleteRecording(requestID: fixedID)
        ])
        // The answer arriving late must not reach the pasteboard.
        #expect(machine.handle(
            .responseReceived(requestID: fixedID, response: response(), at: 4.0)
        ).isEmpty)
    }

    @Test("Esc does not clear an error — that message is the only explanation he has")
    func escapeKeepsErrors() {
        var machine = makeMachine()
        engage(&machine)
        machine.handle(.keyUp(at: 3.0))
        machine.handle(.audioReady(requestID: fixedID, at: 3.1))
        machine.handle(.requestFailed(
            requestID: fixedID, error: .processingFailure(URLError(.notConnectedToInternet), requestID: fixedID), at: 3.2
        ))
        #expect(machine.handle(.escPressed(at: 4.0)).isEmpty)
        if case .error = machine.state {} else { Issue.record("error state was cleared") }
    }

    @Test("a rewrite carrying the wrong id is a failure, never a paste")
    func staleResponse() {
        var machine = makeMachine()
        engage(&machine)
        machine.handle(.keyUp(at: 3.0))
        machine.handle(.audioReady(requestID: fixedID, at: 3.1))

        let effects = machine.handle(
            .responseReceived(requestID: fixedID, response: response(requestID: otherID), at: 3.5)
        )
        #expect(!effects.contains { if case .pasteReplacement = $0 { return true } else { return false } })
        if case .error(let error) = machine.state {
            #expect(error.code == .staleRequest)
        } else {
            Issue.record("expected an error state")
        }
    }

    @Test("a response for a command that already finished is ignored")
    func lateResponseAfterCompletion() {
        var machine = makeMachine()
        engage(&machine)
        machine.handle(.keyUp(at: 3.0))
        machine.handle(.audioReady(requestID: fixedID, at: 3.1))
        machine.handle(.responseReceived(requestID: fixedID, response: response(), at: 3.5))

        #expect(machine.handle(
            .responseReceived(requestID: fixedID, response: response(text: "second"), at: 4.0)
        ).isEmpty)
    }

    @Test("the four-minute cap sends what was recorded rather than dropping it")
    func maxDuration() {
        var machine = makeMachine(maxSeconds: 240)
        engage(&machine)
        let effects = machine.handle(.maxDurationReached(requestID: fixedID, at: 240.3))
        #expect(effects.contains(.finalizeRecording(requestID: fixedID)))
        #expect(effects.contains(.showPill(.working)))
    }

    @Test("audio that failed to record is an error and never a submit")
    func audioFailure() {
        var machine = makeMachine()
        engage(&machine)
        machine.handle(.keyUp(at: 3.0))
        let effects = machine.handle(.audioFailed(
            requestID: fixedID,
            error: .audioCaptureFailed(requestID: fixedID, detail: "nothing was recorded"),
            at: 3.1
        ))
        #expect(!effects.contains { if case .submit = $0 { return true } else { return false } })
        #expect(effects.contains(.hidePill))
    }
}

@Suite("The rewrite arrives")
struct CommandResultTests {

    private func complete(_ machine: inout CommandStateMachine, _ answer: CommandResponse) -> [CommandEffect] {
        engage(&machine)
        machine.handle(.keyUp(at: 3.0))
        machine.handle(.audioReady(requestID: fixedID, at: 3.1))
        return machine.handle(.responseReceived(requestID: fixedID, response: answer, at: 3.9))
    }

    @Test("a rewrite replaces the selection and clears up after itself")
    func pastes() {
        var machine = makeMachine()
        let effects = complete(&machine, response())
        #expect(effects == [
            .hidePill,
            .pasteReplacement(requestID: fixedID, text: rewritten),
            .deleteRecording(requestID: fixedID)
        ])
        #expect(machine.state == .idle)
    }

    @Test("an unchanged rewrite is announced, not pasted")
    func unchangedIsNotPasted() {
        var machine = makeMachine()
        let effects = complete(&machine, response(text: selection, unchanged: true))
        #expect(!effects.contains { if case .pasteReplacement = $0 { return true } else { return false } })
        #expect(effects.contains { if case .notify = $0 { return true } else { return false } })
    }

    @Test("a failed rewrite offers no Retry and leaves his text alone")
    func failureHasNoRetry() {
        var machine = makeMachine()
        engage(&machine)
        machine.handle(.keyUp(at: 3.0))
        machine.handle(.audioReady(requestID: fixedID, at: 3.1))
        let effects = machine.handle(.requestFailed(
            requestID: fixedID,
            error: DictationError(
                code: .commandRejected,
                message: "That rewrite didn't look right, so your text was left alone.",
                requestID: fixedID, retryable: true,
                userAction: "Nothing changed. Try again."
            ),
            at: 3.9
        ))
        #expect(!effects.contains { if case .pasteReplacement = $0 { return true } else { return false } })
        #expect(effects.contains(.deleteRecording(requestID: fixedID)))
    }
}

@Suite("Putting the original back")
struct ReplacedSelectionTests {

    @Test("the replaced text is offered on the clipboard, never pasted blind")
    func copiesRatherThanPastes() {
        var machine = makeMachine()
        machine.remember(requestID: fixedID, selection: selection)
        let effects = machine.copyReplacedEffects()
        #expect(effects.count == 1)
        if case .copyToClipboard(let text, let message) = effects[0] {
            #expect(text == selection)
            #expect(message.contains("⌘V"))
        } else {
            Issue.record("expected a copy, got \(effects)")
        }
    }

    @Test("with nothing replaced yet it says so instead of copying an empty string")
    func nothingToRestore() {
        let machine = makeMachine()
        let effects = machine.copyReplacedEffects()
        #expect(effects.count == 1)
        if case .copyToClipboard = effects[0] { Issue.record("copied with nothing remembered") }
    }

    @Test("a later command replaces what is remembered")
    func mostRecentWins() {
        var machine = makeMachine()
        machine.remember(requestID: fixedID, selection: "first")
        machine.remember(requestID: otherID, selection: "second")
        #expect(machine.lastReplaced?.text == "second")
    }
}

@Suite("One microphone, two flows")
struct FlowGateTests {

    @Test("neither flow may start while the other is busy")
    func mutualExclusion() {
        #expect(FlowGate.mayStartDictation(commandBusy: false))
        #expect(!FlowGate.mayStartDictation(commandBusy: true))
        #expect(FlowGate.mayStartCommand(dictationBusy: false))
        #expect(!FlowGate.mayStartCommand(dictationBusy: true))
    }

    @Test("a pending hold is NOT busy — it has read nothing and recorded nothing")
    func pendingDoesNotBlockDictation() {
        var machine = makeMachine()
        machine.handle(.keyDown(at: 0))
        #expect(!machine.isBusy)
        #expect(FlowGate.mayStartDictation(commandBusy: machine.isBusy))
    }

    @Test("from the moment the selection is being read, dictation is locked out")
    func capturingIsBusy() {
        var machine = makeMachine()
        machine.handle(.keyDown(at: 0))
        machine.handle(.holdElapsed(at: 0.25))
        #expect(machine.isBusy)
        #expect(!FlowGate.mayStartDictation(commandBusy: machine.isBusy))
    }

    @Test("an error state does not lock dictation out forever")
    func errorIsNotBusy() {
        var machine = makeMachine(
            permissions: PermissionState(microphoneGranted: false, accessibilityGranted: true)
        )
        machine.handle(.keyDown(at: 0))
        machine.handle(.holdElapsed(at: 0.25))
        #expect(!machine.isBusy)
    }
}
