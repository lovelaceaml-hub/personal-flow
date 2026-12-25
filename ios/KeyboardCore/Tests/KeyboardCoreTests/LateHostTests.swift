import Foundation
import Testing
@testable import KeyboardCore

@Suite("An app that shows typed letters late")
struct LateHostTests {
    private let id = UUID()

    private func field(_ before: String, after: String = "", selected: Bool = false, id: UUID? = nil) -> KeyboardDocument {
        KeyboardDocument(id: id ?? self.id, revision: 1, before: before, after: after, hasSelection: selected)
    }

    /// Types one letter every 0.09 seconds, starting at 10, while the app still shows the first text.
    private func typing(_ text: String, after start: String = "") -> (host: LateHost, token: TypedToken?, end: KeyboardDocument) {
        var host = LateHost(), token: TypedToken?, now: TimeInterval = 10, edits = 0
        var current = field(start)
        for letter in text {
            let before = host.expected(at: field(start), edits: edits, now: now)
            token = TypedToken.recording(String(letter), before: before, revision: 1, previous: token)
            current = before.afterInserting(String(letter), revision: 1)
            host.moved(from: before, to: current, start: edits, edits: edits + 1, now: now)
            edits += 1
            now += 0.09
        }
        return (host, token, current)
    }

    @Test("A word is followed however many letters the app is behind")
    func longLag() throws {
        let typed = typing("ovbiously")
        let token = try #require(typed.token)
        #expect(token.literal == "ovbiously")
        #expect(typed.host.expected(at: field("ovb"), edits: 9, now: 10.8).sameInsertionPoint(as: token.document))
        // It still takes the exact text to replace it.
        #expect(!token.matches(field("ovb"), beforeCursor: "ovb"))
        #expect(token.matches(field("ovbiously"), beforeCursor: "ovbiously"))
    }

    @Test("Each letter has its own deadline, and a later one never extends it")
    func deadline() {
        let host = typing("abc").host
        // "" was left at 10, "a" at 10.09.
        #expect(host.expected(at: field(""), edits: 3, now: 10.99).before == "abc")
        #expect(host.expected(at: field(""), edits: 3, now: 11.01).before == "")
        #expect(host.expected(at: field("a"), edits: 3, now: 11.01).before == "abc")
        #expect(host.expected(at: field("a"), edits: 3, now: 11.2).before == "a")
    }

    @Test("Any text that was not ours is a real change")
    func realChanges() {
        let host = typing("abc").host
        for live in [field("x"), field("a", after: "bc"), field("a", selected: true), field("a", id: UUID()), field("abcd")] {
            #expect(host.expected(at: live, edits: 3, now: 10.3) == live)
        }
    }

    @Test("Text from before another edit is not an old report")
    func restart() {
        var host = typing("abc").host
        host.moved(from: field("new "), to: field("new x"), start: 3, edits: 4, now: 10.4)
        #expect(host.expected(at: field("a"), edits: 4, now: 10.5).before == "a")
        #expect(host.expected(at: field("new "), edits: 4, now: 10.5).before == "new x")
    }

    @Test("Once the app has shown newer text, older text is a real change, such as a message that was sent")
    func caughtUp() {
        var host = typing("abc").host
        host.saw(field("a"), now: 10.4)
        #expect(host.expected(at: field(""), edits: 3, now: 10.4).before == "")
        #expect(host.expected(at: field("a"), edits: 3, now: 10.4).before == "abc")
        host.saw(field("abc"), now: 10.5)
        for text in ["", "a", "ab"] { #expect(host.expected(at: field(text), edits: 3, now: 10.5).before == text) }
    }

    @Test("For a second after an edit, only the text it left may be replaced")
    func onlyNewestText() {
        let typed = typing("abc").host
        for text in ["", "ab", "x", "abcd"] { #expect(typed.isBehind(at: field(text), edits: 3, now: 10.3)) }
        #expect(!typed.isBehind(at: field("abc"), edits: 3, now: 10.3))
        // An edit that was not followed, and one from long ago, say nothing.
        #expect(!typed.isBehind(at: field("x"), edits: 4, now: 10.3))
        #expect(!typed.isBehind(at: field("x"), edits: 3, now: 11.3))
        // The f lands while the app shows the text before the i again, so "a i" was never remembered.
        var host = LateHost(), edits = 0
        for (old, new) in [("a", "a "), ("a ", "a i"), ("a ", "a f")] {
            host.moved(from: field(old), to: field(new), start: edits, edits: edits + 1, now: 10)
            host.saw(field(new), now: 10)
            edits += 1
        }
        #expect(host.isBehind(at: field("a i"), edits: 3, now: 10.1))
    }

    @Test("Text that is over says nothing about where the app is now")
    func sameTextLater() {
        var host = LateHost()
        host.moved(from: field(""), to: field("a"), start: 0, edits: 1, now: 10)
        host.saw(field("a"), now: 10)
        host.moved(from: field("a"), to: field(""), start: 1, edits: 2, now: 10.2)
        host.saw(field(""), now: 10.2)
        #expect(host.expected(at: field("a"), edits: 2, now: 10.3).before == "a")
    }

    @Test("Older text that comes back is never a reason to delete, also after the app has shown newer text")
    func olderTextAgain() {
        var host = typing("So if").host
        host.saw(field("So if"), now: 10.4)
        #expect(!host.isBehind(at: field("So if"), edits: 5, now: 10.45))
        host.saw(field("So i"), now: 10.45)
        #expect(host.isBehind(at: field("So i"), edits: 5, now: 10.5))
        // Also when the next letter was typed after the text that came back.
        host.moved(from: field("So i"), to: field("So i "), start: 5, edits: 6, now: 10.5)
        #expect(host.isBehind(at: field("So i"), edits: 6, now: 10.55))
        #expect(!host.isBehind(at: field("So i "), edits: 6, now: 10.55))
        #expect(host.isBehind(at: field("So "), edits: 6, now: 10.55))
        // "So i" was left at 10.5 for the last time.
        #expect(!host.isBehind(at: field("So i"), edits: 6, now: 11.6))
    }

    @Test("After Backspace and the same letter again, the app may still show the text from before both")
    func sameLetterAgain() {
        var host = LateHost()
        host.moved(from: field("So if"), to: field("So i"), start: 0, edits: 1, now: 10)
        host.moved(from: field("So i"), to: field("So if"), start: 1, edits: 2, now: 10.15)
        host.saw(field("So if"), now: 10.15)
        host.saw(field("So i"), now: 10.3)
        #expect(host.isBehind(at: field("So i"), edits: 2, now: 10.35))
        // Once the first of the two is too old to be meant, the app has caught up.
        host = LateHost()
        host.moved(from: field("So if"), to: field("So i"), start: 0, edits: 1, now: 10)
        host.moved(from: field("So i"), to: field("So if"), start: 1, edits: 2, now: 10.5)
        host.saw(field("So if"), now: 11.2)
        #expect(host.expected(at: field("So i"), edits: 2, now: 11.2).before == "So i")
    }

    @Test("A text the field had twice counts as the older of the two, and an unknown text says nothing")
    func shownTwice() {
        var host = LateHost(), edits = 0
        for (old, new) in [("x", "xy"), ("xy", "x"), ("x", "xz")] {
            host.moved(from: field(old), to: field(new), start: edits, edits: edits + 1, now: 10)
            edits += 1
        }
        host.saw(field("x"), now: 10.1)
        #expect(host.expected(at: field("xy"), edits: 3, now: 10.2).before == "xz")
        host.saw(field("other"), now: 10.3)
        #expect(host.expected(at: field("xy"), edits: 3, now: 10.4).before == "xz")
    }

    @Test("Nothing is deleted while the app is behind, or after a letter was deleted that it did not show")
    func behind() {
        var host = typing("abc").host
        #expect(host.isBehind(at: field("ab"), edits: 3, now: 10.3))
        #expect(!host.isBehind(at: field("abc"), edits: 3, now: 10.3))
        host.deletedUnseen(now: 10.3)
        #expect(host.isBehind(at: field("abc"), edits: 4, now: 11.2))
        #expect(!host.isBehind(at: field("abc"), edits: 4, now: 11.4))
    }

    @Test("After Return nothing is expected, but text from before it is still old")
    func afterReturn() {
        var host = typing("abc").host
        host.returned(edits: 4, now: 10.3)
        for text in ["ab", "abc"] {
            #expect(host.expected(at: field(text), edits: 4, now: 10.3).before == text)
            #expect(host.isBehind(at: field(text), edits: 4, now: 10.3))
        }
        #expect(!host.isBehind(at: field("abc\n"), edits: 4, now: 10.3))
        // The first letter of the next message is followed from the empty field.
        host.moved(from: field(""), to: field("x"), start: 4, edits: 5, now: 10.3)
        #expect(host.expected(at: field(""), edits: 5, now: 10.4).before == "x")
        // The app can still show the text before Return then.
        #expect(host.isBehind(at: field("ab"), edits: 5, now: 10.4))
    }

    @Test("After an edit that was not followed, nothing is expected")
    func otherEdits() {
        var host = typing("abc").host
        #expect(host.expected(at: field("a"), edits: 4, now: 10.3).before == "a")
        // The next letter starts over from what the app shows.
        host.moved(from: field("abc"), to: field("abcd"), start: 4, edits: 5, now: 10.3)
        #expect(host.expected(at: field("a"), edits: 5, now: 10.3).before == "a")
    }

    @Test("A field that is emptied after a repair is empty, once the app has shown the repair")
    func emptiedAfterRepair() {
        // The wrong word is deleted letter by letter, so the field passes through empty text.
        func afterRepair(seen: Bool) -> KeyboardDocument {
            var host = LateHost(), edits = 0
            let steps = ["", "t", "te", "teh", "te", "t", "", "the "]
            for (old, new) in zip(steps, steps.dropFirst()) {
                host.moved(from: field(old), to: field(new), start: edits, edits: edits + 1, now: 10)
                edits += 1
            }
            if seen { host.saw(field("the "), now: 10) }
            host.saw(field(""), now: 10.04)
            return host.expected(at: field(""), edits: edits, now: 10.04)
        }
        #expect(afterRepair(seen: true).before == "")
        #expect(afterRepair(seen: false).before == "the ")
    }
}
