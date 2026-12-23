import Testing
@testable import PersonalFlowContracts

struct SmartFormattingTests {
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
