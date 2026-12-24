import Foundation
import Testing
@testable import PersonalFlowCore

private let id = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

@Suite("Spoken commands")
struct VoiceCommandRulesTests {
    @Test("plain commands are understood with capitals, marks and politeness", arguments: [
        ("Scroll down.", VoiceCommand.scroll(.down)), ("Please go back", .back), ("Could you open a new tab, please?", .newTab),
        ("Open Notes.", .open(app: "Notes")), ("Switch to Example Editor", .open(app: "Example Editor")),
        ("Click Reply.", .click(name: "Reply")), ("click on Show Details", .click(name: "Show Details")),
        ("Volume up", .sound(.louder)), ("Copy that.", .copy), ("Close this window", .closeWindow),
        ("Press Return", .press(KeyChord(keyCode: 36))),
        ("Press Command S.", .press(KeyChord(keyCode: 1, modifiers: .command))),
        ("press Command+Shift+Left Arrow", .press(KeyChord(keyCode: 123, modifiers: [.command, .shift])))
    ])
    func understood(words: String, command: VoiceCommand) {
        #expect(VoiceCommandRules.command(from: words) == command)
    }

    @Test("typed words keep their capitals and marks, on one line")
    func typing() {
        #expect(VoiceCommandRules.command(from: "Type Hello, Robin! How are you?") == .type("Hello, Robin! How are you?"))
        #expect(VoiceCommandRules.command(from: "type first\nsecond") == .type("first second"))
        #expect(VoiceCommandRules.command(from: "type") == nil)
    }

    @Test("anything else is no command", arguments: [
        "", "   ", "I will open the window later", "the scroll down button is broken", "press", "press a", "press banana",
        "run rm minus rf", "delete everything", "open", "click"
    ])
    func notUnderstood(words: String) {
        #expect(VoiceCommandRules.command(from: words) == nil)
    }
}

@Suite("What a command may do")
struct VoiceCommandPolicyTests {
    @Test("anything that sends, deletes, buys, closes or is unknown asks first")
    func asks() {
        for name in ["Send", "Next", "Cancel", "Delete", "Buy Now", "Post", "Pay", "Submit", "OK", "Allow", "Reply All", "Next and send", "Frobnicate"] {
            #expect(VoiceCommandPolicy.risk(of: .click(name: name)) == .asks, "\(name)")
        }
        for command in [VoiceCommand.closeTab, .closeWindow, .quit, .press(KeyChord(keyCode: 36)), .press(KeyChord(keyCode: 51)),
                        .press(KeyChord(keyCode: 49)), .press(KeyChord(keyCode: 12, modifiers: .command)),
                        .press(KeyChord(keyCode: 36, modifiers: .command)), .press(KeyChord(keyCode: 6, modifiers: [.command, .shift]))] {
            #expect(VoiceCommandPolicy.risk(of: command) == .asks, "\(command)")
        }
    }

    @Test("looking around does not ask")
    func atOnce() {
        for command in [VoiceCommand.scroll(.down), .open(app: "Notes"), .click(name: "reply"), .click(name: "Back"), .copy, .undo,
                        .press(KeyChord(keyCode: 8, modifiers: .command)), .press(KeyChord(keyCode: 125))] {
            #expect(VoiceCommandPolicy.risk(of: command) == .runsAtOnce, "\(command)")
        }
    }

    @Test("nothing acts on passwords, permissions or an unknown window")
    func closedPlaces() {
        for app in ["com.apple.systempreferences", "com.apple.Passwords", "com.apple.SecurityAgent", "com.1password.1password"] {
            #expect(VoiceCommandPolicy.refusal(of: .click(name: "Back"), inFront: app, secureInput: false) != nil, "\(app)")
        }
        #expect(VoiceCommandPolicy.refusal(of: .type("word"), inFront: "com.example.editor", secureInput: true) != nil)
        #expect(VoiceCommandPolicy.refusal(of: .copy, inFront: nil, secureInput: false) != nil)
        #expect(VoiceCommandPolicy.refusal(of: .copy, inFront: "com.example.editor", secureInput: false) == nil)
        #expect(VoiceCommandPolicy.refusal(of: .open(app: "Notes"), inFront: "com.apple.systempreferences", secureInput: false) == nil)
    }

    @Test("names match apart from capitals, accents and marks, and never nearly")
    func names() {
        #expect(VoiceCommandPolicy.comparable("Save As…") == VoiceCommandPolicy.comparable("save as"))
        #expect(VoiceCommandPolicy.comparable("Résumé") == VoiceCommandPolicy.comparable("resume"))
        #expect(VoiceCommandPolicy.comparable("Send") != VoiceCommandPolicy.comparable("Send Later"))
    }
}

@Suite("One command at a time")
struct ControlStateMachineTests {
    private func listening() -> ControlStateMachine {
        var machine = ControlStateMachine(makeRequestID: { id })
        #expect(machine.handle(.start(at: 0)).first == .startListening(requestID: id))
        return machine
    }

    @Test("a short pause after speaking ends it, and a harmless command runs once")
    func pauseEnds() {
        var machine = listening()
        #expect(machine.handle(.level(0.02, at: 2)).isEmpty, "waiting for the first word is no pause")
        #expect(machine.handle(.level(0.5, at: 3)).isEmpty)
        #expect(machine.handle(.level(0.02, at: 3.8)).isEmpty)
        #expect(machine.handle(.level(0.02, at: 4.1)) == [.transcribe(requestID: id)])
        #expect(machine.handle(.level(0.02, at: 4.2)).isEmpty)
        #expect(machine.handle(.heard(requestID: id, "Scroll down")) == [.drop(requestID: id), .hidePill, .run(.scroll(.down))])
        #expect(machine.handle(.heard(requestID: id, "Scroll down")).isEmpty)
        #expect(!machine.isBusy)
    }

    @Test("silence, a click and the limit all turn the microphone off")
    func everyWayOut() {
        var silent = listening()
        #expect(silent.handle(.level(0, at: 5)).first == .drop(requestID: id))
        var clicked = listening()
        #expect(clicked.handle(.stop(at: 1)) == [.transcribe(requestID: id)])
        var noisy = listening()
        #expect(noisy.handle(.limitReached(requestID: id)) == [.transcribe(requestID: id)])
        #expect(noisy.handle(.limitReached(requestID: id)).isEmpty)
    }

    @Test("a risky command runs only after a yes, and only once")
    func asksFirst() {
        var machine = listening()
        _ = machine.handle(.stop(at: 1))
        #expect(machine.handle(.heard(requestID: id, "Click Send"))
            == [.drop(requestID: id), .ask(requestID: id, .click(name: "Send"))])
        #expect(machine.handle(.heard(requestID: id, "yes")).isEmpty, "speech is no yes")
        #expect(machine.handle(.approve(requestID: id, at: 9)).isEmpty, "the question is not on the screen yet")
        _ = machine.handle(.questionShown(requestID: id, at: 10))
        #expect(machine.handle(.approve(requestID: id, at: 10.3)).isEmpty, "too soon to have read it")
        #expect(machine.handle(.approve(requestID: UUID(), at: 12)).isEmpty)
        #expect(machine.handle(.approve(requestID: id, at: 12)) == [.hidePill, .run(.click(name: "Send"))])
        #expect(machine.handle(.approve(requestID: id, at: 13)).isEmpty)
    }

    @Test("the start sound does not end it before a word was said")
    func startSound() {
        var machine = listening()
        #expect(machine.handle(.level(0.4, at: 0.2)).isEmpty)
        #expect(machine.handle(.level(0.01, at: 2)).isEmpty)
        #expect(machine.handle(.level(0.4, at: 3)).isEmpty)
        #expect(machine.handle(.level(0.01, at: 4.1)) == [.transcribe(requestID: id)])
        // One quick word during the sound is not thrown away.
        var quick = listening()
        _ = quick.handle(.level(0.4, at: 0.2))
        #expect(quick.handle(.level(0.01, at: 5)) == [.transcribe(requestID: id)])
    }

    @Test("a noisy room does not keep it open")
    func noise() {
        var machine = listening()
        _ = machine.handle(.level(0.6, at: 1))
        #expect(machine.handle(.level(0.1, at: 2.1)) == [.transcribe(requestID: id)])
    }

    @Test("the third click, a repeat and a held key do nothing, and the next click ends it")
    func presses() {
        var machine = listening()
        #expect(machine.press(at: 0.3) == .ignored)
        #expect(machine.press(at: 0.9) == .ignored, "still held")
        machine.released()
        #expect(machine.press(at: 2) == .endsListening)
        _ = machine.handle(.stop(at: 2))
        machine.released()
        _ = machine.handle(.heard(requestID: id, "Quit"))
        #expect(machine.press(at: 4) == .dismisses, "a click of the trigger is no yes")
        _ = machine.handle(.cancel)
        #expect(machine.press(at: 4.2) == .ignored, "nor the start of a dictation")
        machine.released()
        #expect(machine.press(at: 6) == .free)
        #expect(machine.press(at: 6.2) == .free, "the double click that starts the next one is left alone")
    }

    @Test("Esc ends every step and nothing runs afterwards")
    func cancel() {
        for steps in 0...2 {
            var machine = listening()
            if steps > 0 { _ = machine.handle(.stop(at: 1)) }
            if steps > 1 { _ = machine.handle(.heard(requestID: id, "Quit")) }
            #expect(machine.handle(.cancel) == [.drop(requestID: id), .hidePill])
            #expect(machine.handle(.heard(requestID: id, "Scroll down")).isEmpty)
            #expect(machine.handle(.approve(requestID: id, at: 20)).isEmpty)
        }
    }

    @Test("what was not understood does nothing and is shown")
    func notUnderstood() {
        var machine = listening()
        _ = machine.handle(.stop(at: 1))
        #expect(machine.handle(.heard(requestID: id, "Make me a sandwich"))
            == [.drop(requestID: id), .tell("No command: “Make me a sandwich”")])
        #expect(!machine.isBusy)
    }
}
