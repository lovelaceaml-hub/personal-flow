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

    @Test func spokenMarkersAndTitles() {
        let input = "Here’s a list of things to finish. The walls are clean. Tables are ready Third, check the lights."
        let numbered = "Here’s a list of things to finish:\n1. The walls are clean\n2. Tables are ready\n3. Check the lights"
        #expect(QuickTextEdit.numbered.apply(to: input) == numbered)
        #expect(QuickTextEdit.numbered.apply(to: numbered) == numbered)
        #expect(QuickTextEdit.bullets.apply(to: input) == "Here’s a list of things to finish:\n- The walls are clean\n- Tables are ready\n- Check the lights")
        #expect(QuickTextEdit.checklist.apply(to: "Make a list one check the seats two clear the doors three lock up") ==
                "- [ ] Check the seats\n- [ ] Clear the doors\n- [ ] Lock up")
        #expect(QuickTextEdit.numbered.apply(to: "Here is a list of workshop updates. We confirmed the venue. We ordered chairs. We printed tickets.") ==
                "Here is a list of workshop updates:\n1. We confirmed the venue\n2. We ordered chairs\n3. We printed tickets")
    }

    @Test func partiallyMarkedLines() {
        let jobs = "1. Make notes\n2. Record them\n3. Pay rent"
        #expect(QuickTextEdit.numbered.apply(to: "Project list:\n1. Make notes 2. Record them\n3. Pay rent") == "Project list:\n" + jobs)
        #expect(QuickTextEdit.numbered.apply(to: "- Make notes\n1. Record them\n2. Pay rent") == jobs)
        #expect(QuickTextEdit.numbered.apply(to: "1. Make notes\n1. Record them\n1. Pay rent") == jobs)
        let partial = "2. Record them\n3. Pay rent"
        #expect(QuickTextEdit.numbered.apply(to: partial) == partial)
        #expect(QuickTextEdit.numbered.apply(to: "- Pack supplies\nConfirm seats\nPrint tickets") ==
                "1. Pack supplies\n2. Confirm seats\n3. Print tickets")
        let expected = "List of jobs:\n1. Pack supplies\n2. Confirm seats\n3. Print tickets"
        #expect(QuickTextEdit.numbered.apply(to: "List of jobs:\n1. Pack supplies 2. Confirm seats 3. Print tickets.") == expected)
        #expect(QuickTextEdit.numbered.apply(to: "List of jobs:\n1. Pack supplies\nConfirm seats\nPrint tickets") == expected)
    }

    @Test func listKeepsLiteralsAndQuantities() {
        let references = "List of jobs: 1. Check section 2. 2. Print 3 copies."
        #expect(QuickTextEdit.numbered.apply(to: references) == "List of jobs:\n1. Check section 2\n2. Print 3 copies")
        #expect(QuickTextEdit.bullets.apply(to: references) == "List of jobs:\n- Check section 2\n- Print 3 copies")
        #expect(QuickTextEdit.checklist.apply(to: references) == "List of jobs:\n- [ ] Check section 2\n- [ ] Print 3 copies")
        #expect(QuickTextEdit.numbered.apply(to: "Here is a list of supplies: one cutting board, two drinking glasses, three baking sheets.") ==
                "Here is a list of supplies:\n1. One cutting board\n2. Two drinking glasses\n3. Three baking sheets")
        #expect(QuickTextEdit.numbered.apply(to: "List of departments: first aid, second line, third party.") ==
                "List of departments:\n1. First aid\n2. Second line\n3. Third party")
        let checks = "One check per box, two check marks per page, three check marks total."
        #expect(QuickTextEdit.numbered.apply(to: checks) == checks)
        let literal = "First, open https://example.com/room2. Second, keep \"third, wait\". Third, print 3 labels."
        #expect(QuickTextEdit.numbered.apply(to: literal) == "1. Open https://example.com/room2.\n2. Keep \"third, wait\"\n3. Print 3 labels")
        let quantities = "Here is a list of supplies one bottle two pens three notebooks"
        #expect(QuickTextEdit.numbered.apply(to: quantities) == quantities)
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
