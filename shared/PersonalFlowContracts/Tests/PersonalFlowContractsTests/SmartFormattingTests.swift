import Testing
@testable import PersonalFlowContracts

struct SmartFormattingTests {
    @Test func spokenLists() {
        let cases = [
            ("One, pack bags. Two, check tickets.", "1. pack bags.\n2. check tickets."),
            ("My list: number one pack bags number two check tickets", "My list:\n1. pack bags\n2. check tickets"),
            ("Shopping list colon apples comma pears comma and milk.", "Shopping list:\n- apples\n- pears\n- milk."),
            ("First call Sam. Second send notes. Third buy milk.", "1. call Sam.\n2. send notes.\n3. buy milk."),
            ("Shopping list: apples, bananas and milk.", "Shopping list:\n- apples\n- bananas\n- milk."),
            ("Make a numbered list apples; bananas; milk.", "1. apples\n2. bananas\n3. milk."),
            ("First buy milk second call Sam third go home", "1. buy milk\n2. call Sam\n3. go home"),
            ("Hello new line Thanks", "Hello\nThanks"),
            ("Shopping list: 3.14 pies, milk, and bread.", "Shopping list:\n- 3.14 pies\n- milk\n- bread."),
            ("Make a bulleted list [[PF_SNIP_0]]; milk", "- [[PF_SNIP_0]]\n- milk"),
            ("Bullet point call Sam. Bullet point buy milk.", "- call Sam.\n- buy milk."),
            ("Checklist item call Sam. Checklist item buy milk.", "- [ ] call Sam.\n- [ ] buy milk."),
            ("First, buy milk. Second, call Sam. Third, go home.", "1. buy milk.\n2. call Sam.\n3. go home."),
            ("Hello. New paragraph Thanks again.", "Hello.\n\nThanks again.")
        ]
        for (input, expected) in cases {
            let formatted = SmartFormatting.format(input)
            #expect(formatted == expected)
            #expect(SmartFormatting.format(formatted) == formatted)
        }
    }

    @Test func inlineNumberedListsAndExplicitHeadings() {
        let examples = [
            ("1. get milk 2. call Sam 3. read notes", "1. get milk\n2. call Sam\n3. read notes"),
            ("Steps: 1) get milk 2) call Sam", "Steps: 1) get milk\n2) call Sam"),
            ("Heading: Shopping. Buy milk.", "Shopping\n\nBuy milk."),
            ("Version 1. 2. Release notes.", "Version 1. 2. Release notes."),
            ("1. Already formatted\n2. Second item", "1. Already formatted\n2. Second item")
        ]
        for (source, expected) in examples {
            #expect(SmartFormatting.format(source) == expected)
        }
    }

    @Test func protectsLiteralText() {
        for input in [
            "I need a new line of credit.",
            "One cup and two spoons.",
            "I came first and my friend came second today.",
            "Use a comma before the next word.",
            "A bullet point is useful.",
            "First, think carefully.",
            "Send to user@example.com. New line Thanks.",
            "Say \"bullet point\" in the example.",
            "let value = new line",
            "- apples\n- bananas"
        ] {
            #expect(SmartFormatting.format(input) == input)
        }
    }

    @Test func continuesAndEndsLists() {
        #expect(SmartFormatting.nextListPrefix(for: "- apples") == "- ")
        #expect(SmartFormatting.nextListPrefix(for: "- [x] done") == "- [ ] ")
        #expect(SmartFormatting.nextListPrefix(for: "9. item") == "10. ")
        #expect(SmartFormatting.nextListPrefix(for: "9) item") == "10) ")
        #expect(SmartFormatting.nextListPrefix(for: "* item") == "* ")
        #expect(SmartFormatting.nextListPrefix(for: "[ ] item") == "[ ] ")
        for marker in ["-", "- ", "• ", "* ", "[ ] ", "- [x] ", "1.", "2) "] {
            #expect(SmartFormatting.emptyListMarker(marker))
            #expect(SmartFormatting.nextListPrefix(for: marker) == nil)
        }
        #expect(!SmartFormatting.emptyListMarker("ordinary prose"))
    }
}
