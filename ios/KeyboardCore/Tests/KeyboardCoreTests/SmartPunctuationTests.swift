import Testing
@testable import KeyboardCore

struct SmartPunctuationTests {
    @Test func sentenceCapitalizationAndListMarkers() {
        for text in ["Hello. ", "Hello!\" ", "Really?’ ", "List:\n", "- ", "- [ ] ", "12. "] {
            #expect(TypingBehavior.shouldCapitalizeNext(before: text, mode: .sentences))
        }
        for text in ["Dr. ", "e.g. ", "3.14 ", "hello."] {
            #expect(!TypingBehavior.shouldCapitalizeNext(before: text, mode: .sentences))
        }
        #expect(!TypingBehavior.shouldCapitalizeNext(before: "Hello. ", mode: .none))
    }

    @Test func typedSpacingAndCapitalization() {
        #expect(SmartPunctuation.edit(before: "hello ", after: "", inserting: ",") == .init(deleteBackward: 1, insert: ","))
        #expect(SmartPunctuation.edit(before: "hello,", after: "", inserting: "w") == .init(deleteBackward: 0, insert: " w"))
        #expect(SmartPunctuation.edit(before: "hello!", after: "", inserting: "w", capitalize: true) == .init(deleteBackward: 0, insert: " W"))
        #expect(SmartPunctuation.edit(before: "hello.", after: "", inserting: "w", capitalize: true) == .init(deleteBackward: 0, insert: " W"))
        #expect(SmartPunctuation.edit(before: "hello!", after: "", inserting: "w") == .init(deleteBackward: 0, insert: " w"))
    }

    @Test func protectsStructuredText() {
        for (before, key) in [("a@b.", "c"), ("https://example.", "c"), ("3.", "1"), ("v1.", "a"), ("e.g.", "a"), ("example.", "c"), ("github.", "c"), ("index.", "s"), ("wait..", "."), ("let x = ", ";"), ("12:", "3")] {
            #expect(SmartPunctuation.edit(before: before, after: "", inserting: key, capitalize: true) == nil)
        }
    }
}
