import Foundation
import Testing
@testable import KeyboardCore

@Suite("Auto-capitalisation follows the sentence, not the keystroke")
struct AutoCapitalizationTests {

    private func capitalises(_ before: String?, _ mode: TypingBehavior.Autocapitalization = .sentences) -> Bool {
        TypingBehavior.shouldCapitalizeNext(before: before, mode: mode)
    }

    @Test("an empty field starts capitalised")
    func emptyField() {
        #expect(capitalises(nil))
        #expect(capitalises(""))
        #expect(capitalises("   "))
    }

    @Test("mid-sentence stays lower case")
    func midSentence() {
        #expect(!capitalises("Hello there"))
        #expect(!capitalises("Hello "))
        #expect(!capitalises("we met on tuesday,"))
    }

    @Test("after a finished sentence and a space, capitalise")
    func afterSentence() {
        #expect(capitalises("Hello there. "))
        #expect(capitalises("Really! "))
        #expect(capitalises("Did you? "))
        #expect(capitalises("Hello there.  "))     // two spaces still ends a sentence
    }

    @Test("a full stop with the cursor right after it does not capitalise yet")
    func stopWithoutSpace() {
        // "3.14" and "e.g." are the cases this protects: capitalising straight after a dot
        // turns a decimal into "3.14" → "3.1" + "4"… and an abbreviation into nonsense.
        #expect(!capitalises("Hello there."))
        #expect(!capitalises("3."))
    }

    @Test("a new line starts a sentence")
    func afterNewline() {
        #expect(capitalises("Shopping list:\n"))
        #expect(capitalises("one\n"))
    }

    @Test("the field's own setting wins")
    func respectsFieldMode() {
        // A username or URL field asks for no capitalisation and must get none, however
        // sentence-like the text looks.
        #expect(!capitalises("Hello. ", .none))
        #expect(!capitalises("", .none))
        #expect(capitalises("hello", .allCharacters))
        #expect(!capitalises("hello. ", .words))   // handled per-word by the field, not here
    }
}

@Suite("Double space becomes a full stop, but only where it should")
struct DoubleSpaceTests {

    private func completes(_ before: String?, _ elapsed: TimeInterval = 0.2) -> Bool {
        TypingBehavior.completesSentence(before: before, secondsSincePreviousSpace: elapsed)
    }

    @Test("two quick spaces after a word become a full stop")
    func afterWord() {
        #expect(completes("see you at seven "))
        #expect(completes("room 7 "))
        #expect(completes("(as agreed) "))
        #expect(completes("\"quoted\" "))
    }

    @Test("two spaces far apart are just two spaces")
    func outsideTheWindow() {
        // He paused, came back, and hit space again. Turning that into a full stop would be
        // the keyboard inventing punctuation he never asked for.
        #expect(!completes("see you at seven ", 5))
        #expect(!completes("see you at seven ", TypingBehavior.doubleSpaceWindow + 0.01))
    }

    @Test("never after punctuation, another space, or nothing at all")
    func refusesWhereItWouldBeWrong() {
        #expect(!completes("done. "))          // would produce ".."
        #expect(!completes("done ! "))
        #expect(!completes("word  "))          // already two spaces
        #expect(!completes(" "))               // start of the field
        #expect(!completes(""))
        #expect(!completes(nil))
    }

    @Test("a space that has not been typed yet is not a double space")
    func requiresATrailingSpace() {
        #expect(!completes("hello"))
    }
}

@Suite("Error codes become sentences he can act on")
struct ErrorMessageTests {

    @Test("every code the app can send has a human sentence")
    func knownCodes() {
        // These are the codes SessionHost actually writes into a result envelope. A code
        // reaching the keyboard with no mapping would be shown raw, which is honest but
        // useless — so the mapping is pinned.
        for code in ["microphone_denied", "session_dead", "unauthorized", "daemon_unreachable",
                     "busy_timeout", "model_missing", "asr_failure", "stale_request",
                     "app_group_unavailable", "keyboard_full_access_off"] {
            let message = KeyboardSession.message(for: code)
            #expect(message != code, "\(code) has no human sentence")
            #expect(!message.isEmpty)
        }
    }

    @Test("an unknown code falls through as itself rather than as 'something went wrong'")
    func unknownCode() {
        #expect(KeyboardSession.message(for: "brand_new_code") == "brand_new_code")
    }

    @Test("the messages that mean 'it is saved' say so")
    func sayWhenNothingWasLost() {
        // The contract promises no dictation is ever lost. When the failure is a network
        // one, the recording really is still on the phone — and he has no way to know that
        // unless the keyboard says it.
        #expect(KeyboardSession.message(for: "daemon_unreachable").contains("saved"))
        #expect(KeyboardSession.message(for: "busy_timeout").contains("saved"))
        #expect(KeyboardSession.message(for: "model_missing").contains("saved"))
    }
}

@Suite("Status")
struct KeyboardStatusTests {

    @Test("busy states refuse a second dictation, blocking states do not block typing")
    func statusFlags() {
        #expect(KeyboardSession.Status.waitingForHost.isBusy)
        #expect(KeyboardSession.Status.recording.isBusy)
        #expect(KeyboardSession.Status.uploading.isBusy)
        #expect(!KeyboardSession.Status.idle.isBusy)
        #expect(!KeyboardSession.Status.deadSession.isBusy)

        // isBlocking only ever disables the mic key — every letter stays typeable, because
        // a keyboard that stops typing because a Mac is asleep is a broken keyboard.
        #expect(KeyboardSession.Status.noFullAccess.isBlocking)
        #expect(KeyboardSession.Status.deadSession.isBlocking)
        #expect(!KeyboardSession.Status.uploading.isBlocking)
    }

    @Test("an unpolished result is distinguishable from a finished one")
    func unpolishedIsVisible() {
        let offline = KeyboardSession.Status.Result(
            requestID: UUID(), text: "hi", autoInserted: true, isPolished: false
        )
        let polished = KeyboardSession.Status.Result(
            requestID: offline.requestID, text: "hi", autoInserted: true, isPolished: true
        )
        // Same text, different provenance. The keyboard has to be able to tell them apart
        // or the on-device fallback silently passes for the real thing.
        #expect(offline != polished)
        #expect(!offline.isPolished)
    }
}
