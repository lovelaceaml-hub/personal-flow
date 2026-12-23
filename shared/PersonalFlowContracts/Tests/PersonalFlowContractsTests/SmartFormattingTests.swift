import Foundation
import Testing
@testable import PersonalFlowContracts

struct SmartFormattingTests {
    @Test func listsGetTheirOwnLines() {
        let list = "- Milk\n- Eggs"
        for (text, before, after, expected) in [
            (list, nil, nil, list), (list, "", "", list),
            (list, "Buy", nil, "\n" + list), (list, "Buy ", "", "\n" + list),
            (list, "Hi.\n", nil, list), (list, "Hi.\n  ", "\nBye", list),
            (list, "Hi.\nBuy ", "now", "\n" + list + "\n"), (list, nil, " now", list + "\n"),
            ("1. Milk\n2. Eggs", "Buy ", nil, "\n1. Milk\n2. Eggs"), ("- [ ] Milk", "Buy ", nil, "\n- [ ] Milk"),
            // The list is only at one end, so only that end changes.
            ("Buy:\n- Milk\n- Eggs", "Hi. ", "Bye", "Buy:\n- Milk\n- Eggs\n"),
            ("- Milk\n- Eggs\n\nThanks.", "Hi. ", "Bye", "\n- Milk\n- Eggs\n\nThanks."),
            // Not lists.
            ("Hello there", "Hi. ", "Bye", "Hello there"), ("1. Main Street", "Go to ", "now", "1. Main Street"),
            ("1. Milk; 2. Eggs", "Buy ", "now", "1. Milk; 2. Eggs"),
        ] as [(String, String?, String?, String)] {
            #expect(SmartFormatting.placed(text, before: before, after: after) == expected)
            #expect(SmartFormatting.placed(text, before: before, after: after, isSingleLine: true) == text)
        }
    }

    @Test func placementReadsTheFieldAroundTheSelection() {
        let list = "- Milk\n- Eggs"
        func placed(_ field: String, _ location: Int, _ length: Int = 0) -> String {
            SmartFormatting.placed(list, in: field, selection: NSRange(location: location, length: length))
        }
        #expect(placed("", 0) == list)
        #expect(placed("Buy now", 4) == "\n" + list + "\n")
        #expect(placed("Buy this", 4, 4) == "\n" + list, "The selection is replaced, so nothing follows.")
        #expect(placed("🙂\nnow", 3) == list + "\n", "Offsets are in UTF-16 units.")
        #expect(placed("Buy", 9) == list, "A field that changed is not guessed at.")
    }

    @Test func continuesAndEndsLists() {
        #expect(SmartFormatting.nextListPrefix(for: "- apples") == "- ")
        #expect(SmartFormatting.nextListPrefix(for: "- [x] done") == "- [ ] ")
        #expect(SmartFormatting.nextListPrefix(for: "9. item") == "10. ")
        #expect(SmartFormatting.nextListPrefix(for: "9) item") == "10) ")
        #expect(SmartFormatting.nextListPrefix(for: "* item") == "* ")
        #expect(SmartFormatting.nextListPrefix(for: "[ ] item") == "[ ] ")
        #expect(SmartFormatting.nextListPrefix(for: "  - nested") == "  - ")
        #expect(SmartFormatting.nextListPrefix(for: "   2. nested") == "   3. ")
        for marker in ["-", "- ", "• ", "* ", "[ ] ", "- [x] ", "1.", "2) "] {
            #expect(SmartFormatting.emptyListMarker(marker))
            #expect(SmartFormatting.nextListPrefix(for: marker) == nil)
        }
        #expect(!SmartFormatting.emptyListMarker("ordinary prose"))
    }
}
