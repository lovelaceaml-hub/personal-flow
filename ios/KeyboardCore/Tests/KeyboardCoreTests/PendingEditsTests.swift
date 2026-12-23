import Foundation
import Testing
@testable import KeyboardCore

@Suite("Pending edits")
struct PendingEditsTests {
    private let id = UUID()

    private func field(_ before: String, after: String = "", revision: Int = 1, selected: Bool = false,
                       id: UUID? = nil) -> KeyboardDocument {
        KeyboardDocument(id: id ?? self.id, revision: revision, before: before, after: after, hasSelection: selected)
    }

    private func everything(_ before: String, at time: TimeInterval) -> PendingEdits {
        let receipt = KeyboardEditReceipt(field(before), at: time)
        var edits = PendingEdits()
        edits.space = (time, receipt)
        edits.suggestedSpace = receipt
        edits.emoji = receipt
        edits.punctuation = receipt
        edits.listMarker = receipt
        edits.snippet = (";ab", receipt)
        edits.correction = CorrectionUndo(receipt: receipt, remove: before, restore: "")
        edits.replacement = .init(original: ";ab ", replacement: before, receipt: receipt)
        edits.dictation = receipt
        edits.key = (field(""), receipt)
        return edits
    }

    private func count(_ edits: PendingEdits) -> Int {
        [edits.space != nil, edits.suggestedSpace != nil, edits.emoji != nil, edits.punctuation != nil,
         edits.listMarker != nil, edits.snippet != nil, edits.correction != nil, edits.replacement != nil,
         edits.dictation != nil, edits.key != nil].filter { $0 }.count
    }

    @Test("One or two host reports of the same text keep every edit")
    func echoes() {
        var edits = everything("hello ", at: 10)
        for revision in [2, 3] { edits.reconcile(at: field("hello ", revision: revision), now: 20) }
        #expect(count(edits) == 10)
        #expect(edits.space?.receipt.isCurrent(at: field("hello ", revision: 3)) == true)
    }

    @Test("Different text, a moved cursor, a selection, another field or none ends every edit")
    func ended() {
        for live in [field("hello", revision: 2), field("hello", after: " ", revision: 2),
                     field("hello ", revision: 2, selected: true), field("hello ", id: UUID()), nil] {
            var edits = everything("hello ", at: 10)
            edits.reconcile(at: live, now: 11)
            #expect(count(edits) == 0)
        }
    }

    @Test("A host still catching up does not end an edit, but nothing may act on it yet")
    func lagging() {
        var edits = everything("hello ", at: 10)
        edits.reconcile(at: field("hello", revision: 2), now: 10.05)
        #expect(count(edits) == 10)
        #expect(edits.space?.receipt.isCurrent(at: field("hello", revision: 2)) == false)
        edits.reconcile(at: field("hello", revision: 3), now: 10.2)
        #expect(count(edits) == 0)
    }

    @Test("A suggestion's own space is used once, and only where it still stands")
    func suggestedSpace() {
        var edits = everything("you ", at: 10)
        let first = edits.takeSuggestedSpace(at: field("you ", revision: 3))
        let second = edits.takeSuggestedSpace(at: field("you ", revision: 3))
        #expect(first && !second)
        edits = everything("you ", at: 10)
        let moved = edits.takeSuggestedSpace(at: field("yo", after: "u ", revision: 3))
        #expect(!moved)
    }

    @Test("Space over a suggestion's space is absorbed once, and punctuation still closes it up")
    func absorbedSpace() {
        var edits = everything("you ", at: 10)
        let live = field("you ", revision: 3)
        let first = edits.absorbSpace(at: live)
        let kept = edits
        let second = edits.absorbSpace(at: live)
        #expect(first && !second && edits.suggestedSpace == nil)
        edits = kept
        let punctuated = edits.takeSuggestedSpace(at: live)
        #expect(punctuated)
        edits = kept
        edits.suggestedSpace = KeyboardEditReceipt(live)
        let next = edits.absorbSpace(at: live)
        #expect(next, "A new suggestion starts over.")
    }

    @Test("Capitals follow the text the host is about to show")
    func projectedText() {
        var edits = PendingEdits()
        edits.key = (field(""), KeyboardEditReceipt(field("H", revision: 2), at: 10))
        #expect(edits.textBefore(at: field("", revision: 2), full: "", now: 10.05) == "H")
        #expect(edits.textBefore(at: field("", revision: 2), full: "", now: 11) == "")
        #expect(edits.textBefore(at: field("H", revision: 3), full: "H", now: 10.05) == "H")
    }

    @Test("Shift turned off by hand stays off until something changes")
    func manualShiftOff() {
        let start = field("")
        var shift = ShiftKey()
        shift.follow(capitalize: true, at: start)
        #expect(shift.state == .oneShot && shift.isAutomatic)
        shift.tap(at: start, now: 1)
        #expect(shift.state == .off)
        shift.follow(capitalize: true, at: field("", revision: 3))
        #expect(shift.state == .off)
        shift.consumedByCharacter()
        shift.follow(capitalize: true, at: field("a. ", revision: 4))
        #expect(shift.state == .oneShot)

        shift = ShiftKey()
        shift.tap(at: start, now: 1)
        shift.follow(capitalize: true, at: field("Hi. ", revision: 2))
        #expect(shift.state == .oneShot)
    }

    @Test("Shift turned on by hand outlasts the text around it, and Caps Lock outlasts typing")
    func manualShiftOn() {
        var shift = ShiftKey()
        shift.follow(capitalize: false, at: field("a"))
        shift.tap(at: field("a"), now: 1)
        shift.follow(capitalize: false, at: field("a", revision: 2))
        #expect(shift.state == .oneShot && !shift.isAutomatic)
        shift.tap(at: field("a"), now: 1.1)
        shift.consumedByCharacter()
        shift.follow(capitalize: false, at: field("aB", revision: 3))
        #expect(shift.state == .locked)
    }
}
