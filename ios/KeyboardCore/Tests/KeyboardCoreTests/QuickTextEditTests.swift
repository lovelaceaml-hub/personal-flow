import Testing
@testable import KeyboardCore

struct QuickTextEditTests {
    @Test func formatsAndPreservesItems() {
        #expect(QuickTextEdit.bullets.apply(to: "Apples, pears, milk") == "- Apples\n- pears\n- milk")
        #expect(QuickTextEdit.numbered.apply(to: "- Call Sam\n- Buy milk") == "1. Call Sam\n2. Buy milk")
        #expect(QuickTextEdit.checklist.apply(to: "Call Sam; Buy milk") == "- [ ] Call Sam\n- [ ] Buy milk")
        #expect(QuickTextEdit.checklist.apply(to: "- [x] Call Sam\n- [ ] Buy milk") == "- [x] Call Sam\n- [ ] Buy milk")
        #expect(QuickTextEdit.paragraphs.apply(to: "First line\nSecond line") == "First line\n\nSecond line")
    }

    @Test func cleanupAndSafety() {
        let clean = QuickTextEdit.cleanUp
        #expect(clean.apply(to: "hello  team,we start at 7:30 PM.please bring notes") ==
                "Hello team, we start at 7:30 PM. Please bring notes")
        for text in ["https://example.com/a?x=1", "name@example.com", "`swift test`", "foo_bar"] {
            #expect(clean.apply(to: text) == text)
        }
        let mixed = "hello  team,please check \"Keep This\" at https://example.com/path"
        let result = clean.apply(to: mixed)
        #expect(result.hasPrefix("Hello team, please"))
        #expect(result.contains("\"Keep This\""))
        #expect(result.hasSuffix("https://example.com/path"))
        #expect(clean.apply(to: result) == result)
        #expect(clean.apply(to: "we meet at 7:30 PM.please bring notes") == "We meet at 7:30 PM. Please bring notes")
        #expect(QuickTextEdit.bullets.apply(to: "Hello, we start at 7:30 PM. Please bring notes") ==
                "- Hello, we start at 7:30 PM.\n- Please bring notes")
        #expect(clean.apply(to: "i will call the the office") == "I will call the office")
        let once = clean.apply(to: "do not change  the date: 12/17/2026")
        #expect(clean.apply(to: once) == once)
        #expect(once.contains("not"))
        #expect(once.contains("12/17/2026"))
        #expect(clean.apply(to: "please bring the blue notebook", endsText: true) == "Please bring the blue notebook.")
    }
}
