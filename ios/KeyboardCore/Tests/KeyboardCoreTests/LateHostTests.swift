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
        // Two reports can still cross right after a letter.
        var quick = typing("abc").host
        quick.saw(field("abc"), now: 10.2)
        #expect(quick.expected(at: field("ab"), edits: 3, now: 10.25).before == "abc")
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
        #expect(host.isLatest(field("x"), edits: 5, now: 10.4))
        // The app can still show the text before Return then.
        #expect(host.isBehind(at: field("ab"), edits: 5, now: 10.4))
    }

    @Test("After an edit that was not followed, nothing is expected and no word may wait")
    func otherEdits() {
        var host = typing("abc").host
        #expect(host.isLatest(field("abc"), edits: 3, now: 10.3))
        #expect(!host.isLatest(field("abc"), edits: 4, now: 10.3))
        #expect(host.expected(at: field("a"), edits: 4, now: 10.3).before == "a")
        host.moved(from: field("abc"), to: field("abcd"), start: 4, edits: 5, now: 10.3)
        #expect(!host.isLatest(field("abcd"), edits: 5, now: 11.2))
        #expect(host.isLatest(field("abcd"), edits: 5, now: 11.4))
    }

    private func late(_ parts: [(word: String, rest: String)], after start: String = "") throws -> LateWords {
        var place = field(start), late = LateWords(at: place)
        for part in parts {
            var token: TypedToken?
            for letter in part.word {
                token = TypedToken.recording(String(letter), before: place, revision: 1, previous: token)
                let next = place.afterInserting(String(letter), revision: 1)
                late.typed(String(letter), from: place, to: next, now: 10)
                place = next
            }
            late.finish(try #require(token), boundary: String(part.rest.prefix(1)))
            for character in part.rest {
                let next = place.afterInserting(String(character), revision: 1)
                late.typed(String(character), from: place, to: next, now: 10)
                place = next
            }
        }
        return late
    }

    private let fixes = ["teh": "the", "ovbiously": "obviously", "alot": "a lot"]
    private func fix(_ token: TypedToken, _ before: String, _ boundary: String) -> String? {
        fixes[token.literal].map { before.dropLast(token.literal.count) + $0 }
    }

    @Test("Words finished too early are corrected together, and what follows stays")
    func correctedLater() throws {
        #expect(try late([("teh", " ")]).edit(before: "teh ", fix: fix) == .init(old: "eh ", new: "he "))
        let two = try late([("teh", " "), ("ovbiously", " go")], after: "So ")
        #expect(two.edit(before: "So teh ovbiously go", fix: fix)
                == .init(old: "eh ovbiously go", new: "he obviously go"))
        #expect(try late([("good", " ")]).edit(before: "good ", fix: fix) == nil)
        #expect(try late([("alot", ", b")]).edit(before: "alot, b", fix: fix) == .init(old: "lot, b", new: " lot, b"))
    }

    @Test("Nothing is corrected unless the app shows exactly what was typed")
    func otherText() throws {
        let words = try late([("teh", " n")])
        for before in ["teh ", "teh", "", "teh x", "teh n."] { #expect(words.edit(before: before, fix: fix) == nil) }
    }

    @Test("A word whose space is deleted, or text changed elsewhere, ends the wait")
    func edited() throws {
        var words = try late([("teh", " n")])
        words.deletedLast(from: field("teh n"), to: field("teh "))
        #expect(words.edit(before: "teh ", fix: fix) != nil)
        words.deletedLast(from: field("teh "), to: field("teh"))
        #expect(words.isEmpty)
        words = try late([("teh", " ")])
        words.typed("n", from: field("other "), to: field("other n"))
        #expect(words.isEmpty)
    }

    @Test("The next word goes on after the corrected text")
    func nextWord() throws {
        let next = try #require(typing("ov", after: "teh ").token).moved(to: field("the ov"))
        let longer = TypedToken.recording("b", before: field("the ov"), revision: 1, previous: next)
        #expect(longer?.literal == "ovb" && longer?.preceding.isEmpty == true)
    }

    @Test("A moved cursor, another field or a word the app changed ends the wait")
    func endedByTheApp() throws {
        for live in [field("teh", after: " n"), field("teh n", id: UUID()), field("the n"), field("@teh n"), field("Teh n"),
                     field("teh n", selected: true)] {
            var edits = PendingEdits()
            edits.late = try late([("teh", " n")])
            edits.reconcile(at: live)
            #expect(edits.late == nil, "\(live.before)|\(live.after)")
        }
        var edits = PendingEdits()
        edits.late = try late([("teh", " n")])
        edits.reconcile(at: field("teh n"))
        #expect(edits.late?.isEmpty == false)
    }

    @Test("The text has to stay in view for a moment, and any other text starts that again")
    func settling() throws {
        var words = try late([("teh", " ")])
        let steps: [(KeyboardDocument, TimeInterval, Bool)] = [
            (field("te"), 10, false), (field("teh "), 10.1, false), (field("teh "), 10.12, false),
            (field("Teh "), 10.13, false), (field("teh "), 10.16, false), (field("teh "), 10.22, true)
        ]
        for (live, now, expected) in steps {
            let settled = words.isSettled(at: live, now: now)
            #expect(settled == expected, "\(live.before) at \(now)")
        }
        words.typed("n", from: field("teh "), to: field("teh n"), now: 10.22)
        let afterLetter = words.isSettled(at: field("teh n"), now: 10.23)
        #expect(!afterLetter)
        // Shown too late: the cursor can be anywhere by now.
        var old = try late([("teh", " ")])
        let first = old.isSettled(at: field("teh "), now: 10.35), second = old.isSettled(at: field("teh "), now: 10.45)
        #expect(!first && second && old.isEmpty)
    }
}
