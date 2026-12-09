import Testing
@testable import KeyboardCore

@Suite("QWERTY layout and shift")
struct LayoutTests {

    @Test("letter rows are the real QWERTY rows")
    func letterRows() {
        let layout = KeyboardLayout.layout(for: .letters, hasGlobeKey: true)
        #expect(layout.rows.count == 4)
        #expect(layout.rows[0] == "qwertyuiop".map { .character(String($0)) })
        #expect(layout.rows[1].count == 9)
        #expect(layout.rows[2].first == .shift)
        #expect(layout.rows[2].last == .backspace)
    }

    @Test("the globe key appears only when another keyboard exists")
    func globeKey() {
        let with = KeyboardLayout.layout(for: .letters, hasGlobeKey: true)
        let without = KeyboardLayout.layout(for: .letters, hasGlobeKey: false)
        #expect(with.rows[3].contains(.globe))
        #expect(!without.rows[3].contains(.globe))
    }

    @Test("the bottom row is 123 · (globe) · space · return, and nothing else")
    func bottomRowIsTheReferenceLayout() {
        // Phase 3B moved dictation out of the key rows and onto the Start pill above them,
        // and dropped the `,`/`.` keys with it. This test is here so that layout is a
        // decision with a name on it rather than something a later edit can drift back.
        #expect(KeyboardLayout.layout(for: .letters, hasGlobeKey: false).rows[3]
            == [.plane(.numbers, label: "123"), .space, .return("return")])
        #expect(KeyboardLayout.layout(for: .letters, hasGlobeKey: true, returnLabel: "send").rows[3]
            == [.plane(.numbers, label: "123"), .globe, .space, .return("send")])
    }

    @Test("every plane is reachable and can get back to letters")
    func planesReachable() {
        let letters = KeyboardLayout.layout(for: .letters, hasGlobeKey: false)
        #expect(letters.rows[3].contains(.plane(.numbers, label: "123")))
        let numbers = KeyboardLayout.layout(for: .numbers, hasGlobeKey: false)
        #expect(numbers.rows[2].contains(.plane(.symbols, label: "#+=")))
        #expect(numbers.rows[3].contains(.plane(.letters, label: "ABC")))
        let symbols = KeyboardLayout.layout(for: .symbols, hasGlobeKey: false)
        #expect(symbols.rows[3].contains(.plane(.letters, label: "ABC")))
    }

    @Test("shift: tap capitalises one letter, double-tap locks, tap again unlocks")
    func shift() {
        var shift = ShiftState.off

        shift.tapped(withinDoubleTapWindow: false)
        #expect(shift == .oneShot)
        #expect(shift.producesUppercase)
        shift.consumedByCharacter()
        #expect(shift == .off, "one-shot shift must fall away after a single character")

        shift.tapped(withinDoubleTapWindow: false)
        shift.tapped(withinDoubleTapWindow: true)
        #expect(shift == .locked)
        shift.consumedByCharacter()
        #expect(shift == .locked, "caps lock must survive typing")

        shift.tapped(withinDoubleTapWindow: false)
        #expect(shift == .off)
        #expect(!shift.producesUppercase)
    }

    @Test("punctuation lives on the 123 plane, not around the space bar")
    func lettersPlaneHasNoPunctuationKeys() {
        let letters = KeyboardLayout.layout(for: .letters, hasGlobeKey: false).rows.flatMap { $0 }
        #expect(!letters.contains(.character(".")))
        #expect(!letters.contains(.character(",")))
        // …and it is genuinely reachable there, which is what makes the removal survivable.
        let numbers = KeyboardLayout.layout(for: .numbers, hasGlobeKey: false).rows.flatMap { $0 }
        #expect(numbers.contains(.character(".")))
        #expect(numbers.contains(.character(",")))
    }
}
