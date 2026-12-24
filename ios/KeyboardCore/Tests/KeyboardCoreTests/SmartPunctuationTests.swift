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
    @Test func avoidsTechnicalAndNumericSpacing() {
        for (before, key) in [("v1.", "a"), ("3.", "x"), ("version2!", "a"),
                              ("foo.bar!", "n"), ("example.com,", "n"),
                              ("$12.50 ", "."), ("2026. ", ",")] {
            #expect(SmartPunctuation.edit(before: before, after: "", inserting: key, capitalize: true) == nil)
        }
        #expect(SmartPunctuation.edit(before: "don't!", after: "", inserting: "w", capitalize: true)?.insert == " W")
        #expect(SmartPunctuation.edit(before: "Hello!", after: "", inserting: "w", capitalize: true) == .init(deleteBackward: 0, insert: " W"))
    }

    @Test func respectsFieldCapitalizationModes() {
        #expect(!TypingBehavior.shouldCapitalizeNext(before: "Hello! ", mode: .none))
        #expect(TypingBehavior.shouldCapitalizeNext(before: "Hello! ", mode: .sentences))
        #expect(TypingBehavior.shouldCapitalizeNext(before: "3. ", mode: .sentences))
        #expect(!TypingBehavior.shouldCapitalizeNext(before: "v3. ", mode: .sentences))
        #expect(!TypingBehavior.shouldCapitalizeNext(before: "3.14 ", mode: .sentences))
    }

    /// Types a whole message the way the keyboard does, with capitals as given.
    private func typing(_ text: String) -> String {
        var result = ""
        for character in text {
            let edit = SmartPunctuation.edit(before: result, after: "", inserting: String(character), capitalize: true)
            if edit?.deleteBackward == 1 { result.removeLast() }
            result += edit?.insert ?? String(character)
        }
        return result
    }

    @Test func leavesAddressesFilesAndEmoticonsAlone() {
        for text in ["Go to amazon.com", "Ask john.smith@example.com", "Read the README.md", "Built with Node.js",
                     "Open the .env file", "Use .NET", "Hello :)", "Thanks ;)", "Hi :-)", "Hello :D", "ok :p",
                     "Hmm .5 miles", "See e.g. this", "Go to www.example.com,then"] {
            #expect(typing(text) == text)
        }
    }

    @Test func stillRepairsMissingAndExtraSpaces() {
        #expect(typing("Hello ,world") == "Hello, world")
        #expect(typing("See you there.Bring snacks") == "See you there. Bring snacks")
        #expect(typing("It is done.thanks") == "It is done. Thanks")
        #expect(typing("Is it ok ?") == "Is it ok?")
    }

    @Test func newSentenceStartsAfterNumbersAndShortWords() {
        for text in ["See you at 7. ", "I paid 3.50. ", "So am I. ", "I said no. ", "\"", "(", "Done. \"", "One\n("] {
            #expect(SmartPunctuation.capitalizes(before: text), "\(text)")
        }
        for text in ["Ask Michael J. ", "I. ", "v3. ", "Use v3. ", "He said \"", "Hello (", "hello.\"", "It costs 3.14 "] {
            #expect(!SmartPunctuation.capitalizes(before: text), "\(text)")
        }
    }
}
