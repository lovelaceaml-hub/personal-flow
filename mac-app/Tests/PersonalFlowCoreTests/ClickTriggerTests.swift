import Foundation
import Testing
@testable import PersonalFlowCore

private let first = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

private func makeMachine() -> DictationStateMachine { DictationStateMachine(makeRequestID: { first }) }

private let finalize = [DictationEffect.finalizeRecording(requestID: first)]
private let locked = [DictationEffect.modeEngaged(requestID: first, mode: .handsFree)]
/// The recording is gone before the command is listened to.
private func dropped(at time: Double) -> [DictationEffect] { [.deleteRecording(requestID: first), .startControl(at: time)] }

@Suite("The click trigger")
struct ClickGestureTests {
    @Test("one click records from the press on, the next click stops and pastes")
    func clickStartsAndStops() {
        var machine = makeMachine()
        #expect(machine.handle(.clickDown(at: 10)).first == .startRecording(requestID: first))
        #expect(machine.handle(.clickUp(at: 10.1)) == locked)
        #expect(machine.menuStatus == .recording(.handsFree))
        #expect(machine.handle(.clickDown(at: 14)) == finalize)
        #expect(machine.handle(.clickUp(at: 14.1)).isEmpty)
        #expect(machine.handle(.audioReady(requestID: first, at: 14.2)) == [.submit(requestID: first)])
    }

    @Test("a pulse shorter than a frame, or with no length at all, is a click", arguments: [0, 0.0001, 0.008])
    func pulse(length: Double) {
        var machine = makeMachine()
        machine.handle(.clickDown(at: 10))
        #expect(machine.handle(.clickUp(at: 10 + length)) == locked)
        #expect(machine.handle(.clickDown(at: 12)) == finalize)
    }

    @Test("a slow press of a stiff wheel is still a click, and a hold ends on release")
    func holdIsPushToTalk() {
        var slow = makeMachine()
        slow.handle(.clickDown(at: 10))
        #expect(slow.handle(.clickUp(at: 10.35)) == locked)

        var held = makeMachine()
        held.handle(.clickDown(at: 10))
        #expect(held.handle(.clickUp(at: 12)) == finalize)
        // The next dictation may begin at once.
        held.handle(.audioFailed(requestID: first, error: .microphoneDenied(), at: 12.1))
        #expect(held.handle(.clickDown(at: 12.2)).first == .startRecording(requestID: first))
    }

    @Test("a double click drops the recording and pastes nothing, however often it is clicked", arguments: [0.12, 0.3, 0.5])
    func doubleClick(gap: Double) {
        var machine = makeMachine()
        machine.handle(.clickDown(at: 10))
        machine.handle(.clickUp(at: 10.05))
        #expect(machine.handle(.clickDown(at: 10 + gap)) == dropped(at: 10 + gap))
        #expect(machine.handle(.clickUp(at: 10.05 + gap)).isEmpty)
        #expect(machine.handle(.clickDown(at: 10.2 + gap)).isEmpty, "a third click is not a new dictation")
        #expect(machine.state == .idle && machine.retryableRequestID == nil)
        #expect(machine.handle(.audioReady(requestID: first, at: 11)) == [.deleteRecording(requestID: first)])
        #expect(machine.handle(.clickDown(at: 13)).first == .startRecording(requestID: first))
    }

    @Test("two clicks further apart are a start and a stop, so a short word is pasted")
    func slowDoubleClick() {
        var machine = makeMachine()
        machine.handle(.clickDown(at: 10))
        machine.handle(.clickUp(at: 10.1))
        #expect(machine.handle(.clickDown(at: 10.6)) == finalize)
    }

    @Test("a double click to stop does not start the next recording")
    func doubleClickToStop() {
        var machine = makeMachine()
        machine.handle(.clickDown(at: 10))
        machine.handle(.clickUp(at: 10.1))
        machine.handle(.clickDown(at: 20))
        machine.handle(.clickUp(at: 20.1))
        #expect(machine.handle(.clickDown(at: 20.3)).isEmpty)
        #expect(machine.state == .finalizing(requestID: first))
    }

    @Test("Esc after a click, or while the button is down, cancels, and the release does nothing")
    func escape() {
        for released in [true, false] {
            var machine = makeMachine()
            machine.handle(.clickDown(at: 10))
            if released { machine.handle(.clickUp(at: 10.1)) }
            #expect(machine.handle(.escPressed(at: 11)) == [.deleteRecording(requestID: first)])
            #expect(machine.handle(.clickUp(at: 11.1)).isEmpty)
            #expect(machine.state == .idle)
            #expect(machine.handle(.clickDown(at: 11.2)).first == .startRecording(requestID: first))
        }
        var long = makeMachine()
        long.handle(.clickDown(at: 10))
        long.handle(.clickUp(at: 10.1))
        #expect(long.handle(.escPressed(at: 30)) == [.keepRecording(requestID: first)])
    }

    @Test("repeats of a held key change nothing, and the release after them ends the hold")
    func keyRepeat() {
        var machine = makeMachine()
        machine.handle(.clickDown(at: 10))
        for step in 1...60 { #expect(machine.handle(.clickDown(at: 10 + Double(step) * 0.1)).isEmpty) }
        #expect(machine.handle(.clickUp(at: 16.1)) == finalize)
    }

    @Test("a mapping that repeats the whole press does one thing, not many")
    func repeatedPulses() {
        var machine = makeMachine()
        var effects: [DictationEffect] = []
        for step in 0..<40 {
            effects += machine.handle(.clickDown(at: 10 + Double(step) * 0.05))
            effects += machine.handle(.clickUp(at: 10.01 + Double(step) * 0.05))
        }
        #expect(effects.filter { $0 == .startRecording(requestID: first) }.count == 1)
        #expect(!effects.contains(finalize[0]) && machine.state == .idle)
    }

    @Test("when the release is lost, the recording stays on and the next click stops it")
    func lostRelease() {
        var unnoticed = makeMachine()
        unnoticed.handle(.clickDown(at: 10))
        #expect(unnoticed.handle(.clickDown(at: 15)) == finalize)

        var tapWasOff = makeMachine()
        tapWasOff.handle(.clickDown(at: 10))
        #expect(tapWasOff.handle(.clickReleaseMissed(at: 11)) == locked)
        #expect(tapWasOff.handle(.clickUp(at: 11.5)).isEmpty)
        #expect(tapWasOff.handle(.clickDown(at: 15)) == finalize)
        #expect(tapWasOff.handle(.clickReleaseMissed(at: 16)).isEmpty)
    }

    @Test("a lost release from an earlier recording does not disturb the next one")
    func staleRelease() {
        var machine = makeMachine()
        machine.handle(.clickDown(at: 10))
        machine.handle(.escPressed(at: 10.5))
        machine.handle(.hotkeyDown(at: 20))
        #expect(machine.handle(.clickUp(at: 21)).isEmpty)
        #expect(machine.handle(.hotkeyUp(at: 22)) == finalize)
    }

    @Test("with key and button together, the one that began the recording ends it")
    func bothAtOnce() {
        var key = makeMachine()
        key.handle(.hotkeyDown(at: 10))
        #expect(key.handle(.clickDown(at: 11)).isEmpty)
        #expect(key.handle(.clickUp(at: 11.1)).isEmpty)
        #expect(key.handle(.hotkeyUp(at: 13)) == finalize)

        var button = makeMachine()
        button.handle(.clickDown(at: 10))
        #expect(button.handle(.hotkeyDown(at: 11)).isEmpty)
        #expect(button.handle(.hotkeyUp(at: 12)).isEmpty)
        #expect(button.handle(.clickUp(at: 13)) == finalize)
    }

    @Test("the other trigger may stop a recording that stays on")
    func eitherStops() {
        var clicked = makeMachine()
        clicked.handle(.clickDown(at: 10))
        clicked.handle(.clickUp(at: 10.1))
        #expect(clicked.handle(.hotkeyDown(at: 15)) == finalize)
        #expect(clicked.handle(.hotkeyUp(at: 15.1)).isEmpty)

        var note = makeMachine()
        note.handle(.quickNoteRequested(at: 10))
        #expect(note.handle(.clickDown(at: 10.3)) == finalize)
    }

    @Test("a click in the wait for the second tap of the key keeps the recording on")
    func clickAfterATap() {
        var machine = makeMachine()
        machine.handle(.hotkeyDown(at: 10))
        machine.handle(.hotkeyUp(at: 10.1))
        #expect(machine.handle(.clickDown(at: 10.3)) == locked)
        #expect(machine.handle(.clickUp(at: 10.4)).isEmpty)
        #expect(machine.handle(.tapWindowExpired(requestID: first, at: 10.5)).isEmpty)
        #expect(machine.handle(.clickDown(at: 15)) == finalize)
    }

    @Test("typing while the recording is on does not cancel it")
    func typing() {
        var machine = makeMachine()
        machine.handle(.clickDown(at: 10))
        #expect(machine.handle(.triggerUsedInShortcut(at: 10.2)).isEmpty)
        machine.handle(.clickUp(at: 10.3))
        #expect(machine.handle(.triggerUsedInShortcut(at: 10.4)).isEmpty)
    }

    @Test("a click while the last dictation is being written starts nothing")
    func busy() {
        var machine = makeMachine()
        machine.handle(.clickDown(at: 10))
        machine.handle(.clickUp(at: 12))
        guard case .notify = machine.handle(.clickDown(at: 12.6)).first else { Issue.record("no notice"); return }
        #expect(machine.state == .finalizing(requestID: first))
    }

    @Test("a meeting, a microphone check or a voice edit refuses a dictation, and says which")
    func refusals() {
        #expect(FlowGate.dictationRefusal(meeting: false, microphoneCheck: false, commandBusy: false) == nil)
        #expect(FlowGate.dictationRefusal(meeting: true, microphoneCheck: false, commandBusy: false)?.contains("meeting") == true)
        #expect(FlowGate.dictationRefusal(meeting: false, microphoneCheck: true, commandBusy: false)?.contains("check") == true)
        #expect(FlowGate.dictationRefusal(meeting: false, microphoneCheck: false, commandBusy: true) == FlowGate.dictationBusyMessage)
        // The press was refused, so its release arrives at a machine that is idle.
        var machine = makeMachine()
        #expect(machine.handle(.clickUp(at: 1)).isEmpty)
    }
}

@Suite("Which clicks the app keeps")
struct MouseButtonGateTests {
    @Test("down, drag and up of the assigned button are kept together, and other buttons go through")
    func keepsWholePress() {
        var gate = MouseButtonGate()
        gate.buttons = [2]
        #expect(gate.handle(.down, button: 2, optionHeld: false) == .trigger(down: true))
        #expect(gate.handle(.drag, button: 2, optionHeld: false) == .keep)
        #expect(gate.handle(.up, button: 2, optionHeld: false) == .trigger(down: false))
        for phase in [MouseButtonGate.Phase.down, .drag, .up] { #expect(gate.handle(phase, button: 3, optionHeld: false) == .pass) }
    }

    @Test("Option makes the whole press ordinary, also when Option is let go first")
    func optionClick() {
        var gate = MouseButtonGate()
        gate.buttons = [2]
        #expect(gate.handle(.down, button: 2, optionHeld: true) == .pass)
        #expect(gate.handle(.drag, button: 2, optionHeld: false) == .pass)
        #expect(gate.handle(.up, button: 2, optionHeld: false) == .pass)
        // And Option pressed after the button changes nothing about a press that was kept.
        #expect(gate.handle(.down, button: 2, optionHeld: false) == .trigger(down: true))
        #expect(gate.handle(.up, button: 2, optionHeld: true) == .trigger(down: false))
    }

    @Test("switching the trigger off in the middle never lets a lone release through")
    func changedInTheMiddle() {
        var gate = MouseButtonGate()
        gate.buttons = [2]
        _ = gate.handle(.down, button: 2, optionHeld: false)
        gate.buttons = []
        #expect(gate.handle(.drag, button: 2, optionHeld: false) == .keep)
        #expect(gate.handle(.up, button: 2, optionHeld: false) == .trigger(down: false))
        #expect(gate.handle(.down, button: 2, optionHeld: false) == .pass)
        gate.buttons = [2]
        #expect(gate.handle(.up, button: 2, optionHeld: false) == .pass, "its press went through, so its release does too")
    }

    @Test("after macOS switched the tap off, a missed release is reported once and a held button is still kept")
    func tapWasOff() {
        var gate = MouseButtonGate()
        gate.buttons = [2, 3]
        _ = gate.handle(.down, button: 2, optionHeld: false)
        _ = gate.handle(.down, button: 3, optionHeld: false)
        #expect(gate.tapWasOff { $0 == 3 } == [2])
        #expect(gate.tapWasOff { $0 == 3 }.isEmpty)
        #expect(gate.handle(.up, button: 3, optionHeld: false) == .trigger(down: false))
        #expect(gate.handle(.up, button: 2, optionHeld: false) == .pass)
    }
}

@Suite("Choosing a trigger")
struct TriggerRulesTests {
    private func chord(_ code: UInt16, _ modifiers: KeyChord.Modifiers = [], _ label: String = "D") -> ClickTrigger {
        .keys(KeyChord(keyCode: code, modifiers: modifiers, label: label))
    }

    @Test("F13 to F19, two strong modifiers and extra mouse buttons are fine")
    func allowed() {
        for code: UInt16 in [105, 107, 113, 106, 64, 79, 80] { #expect(TriggerRules.refusal(for: chord(code)) == nil) }
        #expect(TriggerRules.refusal(for: chord(2, [.control, .option, .command])) == nil)
        #expect(TriggerRules.refusal(for: chord(2, [.control, .option])) == nil)
        #expect(TriggerRules.refusal(for: .mouse(2)) == nil && TriggerRules.refusal(for: .mouse(5)) == nil)
    }

    @Test("a shortcut that would take away typing or a common command is refused with the reason")
    func refused() {
        for trigger in [chord(2), chord(2, .shift), chord(2, .option), chord(8, .command), chord(6, [.command, .shift]),
                        chord(122), chord(53), chord(12, [.control, .command]), .mouse(0), .mouse(1)] {
            #expect(TriggerRules.refusal(for: trigger)?.isEmpty == false, "\(trigger.displayName)")
        }
    }

    @Test("what macOS or the app uses now is refused by name")
    func inUse() {
        let used = KeyChord(keyCode: 2, modifiers: [.option, .command])
        #expect(TriggerRules.refusal(for: chord(2, [.option, .command]), system: [used]) == "macOS already uses ⌥⌘D.")
        #expect(TriggerRules.refusal(for: chord(2, [.option, .command]), app: [used]) == "Personal Flow already uses ⌥⌘D.")
    }

    @Test("names are what people call them")
    func names() {
        #expect(ClickTrigger.middleButton.displayName == "Middle button")
        #expect(ClickTrigger.mouse(3).displayName == "Mouse button 4")
        #expect(chord(79).displayName == "F18")
        #expect(chord(2, [.control, .option, .command]).displayName == "⌃⌥⌘D")
    }

    @Test("settings of every earlier version load, and a trigger from a later one costs only itself")
    func savedSettings() throws {
        func load(_ extra: String) throws -> HotkeyBindings {
            let json = #"{"cancelKeyCode":53,"dictate":{"rightCommand":{}},"commandAndPaste":{"rightOption":{}}\#(extra)}"#
            return try JSONDecoder().decode(HotkeyBindings.self, from: Data(json.utf8))
        }
        #expect(try load("").clickToDictate == nil)
        #expect(try load(#","dictateMouseButton":2"#).clickToDictate == .middleButton)
        let later = try load(#","clickToDictate":{"foot":{"_0":1}}"#)
        #expect(later.clickToDictate == nil && later.dictate == .rightCommand)

        for trigger in [ClickTrigger.mouse(4), chord(79), chord(2, [.control, .option, .command])] {
            let saved = HotkeyBindings(clickToDictate: trigger, controlMac: .mouse(4))
            #expect(try JSONDecoder().decode(HotkeyBindings.self, from: JSONEncoder().encode(saved)) == saved)
        }
    }

    @Test("one trigger does one thing")
    func oneTriggerOneThing() {
        let bindings = HotkeyBindings(dictate: .mouseButton(3), clickToDictate: .middleButton, controlMac: chord(79),
                                      commandAndPaste: .mouseButton(5))
        #expect(bindings.purpose(ofButton: 2) == .dictate && bindings.purpose(ofButton: 3) == .dictate)
        #expect(bindings.purpose(ofButton: 4) == nil)
        for taken in [ClickTrigger.middleButton, .mouse(3), .mouse(5)] { #expect(bindings.isUsed(taken, besides: .control)) }
        #expect(!bindings.isUsed(chord(79), besides: .control) && bindings.isUsed(chord(79), besides: .dictate))
        #expect(!bindings.isUsed(.mouse(4), besides: .control))
    }

    @Test("a mouse button chosen as the dictation key in an older version clicks as well")
    func olderMouseKey() {
        #expect(HotkeyBindings(dictate: .mouseButton(3), clickToDictate: .middleButton).clickButtons == [2, 3])
        #expect(HotkeyBindings(clickToDictate: chord(79)).clickButtons.isEmpty)
        #expect(HotkeyBindings(clickToDictate: chord(79)).chord(for: .dictate)?.keyCode == 79)
    }
}

@Suite("The test line in Settings")
struct PressReportTests {
    @Test("it says click, double click, or how long")
    func words() {
        var report = PressReport()
        #expect(report.down("Middle button", at: 1) == "Middle button, pressed")
        #expect(report.up("Middle button", at: 1.1) == "Middle button, click")
        _ = report.down("Middle button", at: 1.3)
        #expect(report.up("Middle button", at: 1.4) == "Middle button, double click")
        _ = report.down("F18", at: 5)
        #expect(report.up("F18", at: 5.8) == "F18, held 0.8 s")
        #expect(report.up("F18", at: 6) == nil)
        _ = report.down("F18", at: 6)
        #expect(report.up("F18", at: 6) == "F18, click")
    }
}
