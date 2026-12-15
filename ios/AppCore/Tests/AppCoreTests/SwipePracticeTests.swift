import Testing
@testable import AppCore

struct SwipePracticeTests {
    @Test func checksEveryPromptAndIgnoresCaseAndPunctuation() {
        for prompt in SwipePractice.prompts {
            #expect(SwipePractice.compare(prompt.uppercased() + ".", with: prompt)?.perfect == true)
        }
    }

    @Test func reportsOnlyTheMissingWordsWithoutShiftingLaterOnes() throws {
        let result = try #require(SwipePractice.compare("hello morning", with: "Hello world good morning"))
        #expect(result.missing == ["world", "good"])
        #expect(result.matched == 2)
        #expect(result.total == 4)
        #expect(result.changed.isEmpty && result.extra == 0)
    }

    @Test func countsOneReplacementAndOneExtraWord() throws {
        let result = try #require(SwipePractice.compare("thank you you for the massage", with: "Thank you for the message"))
        #expect(result.matched == 4 && result.changed == ["message"])
        #expect(result.extra == 1 && !result.perfect)
        #expect(result.missing.isEmpty)
    }

    @Test func emptyAndOversizedPracticeText() {
        #expect(SwipePractice.compare("", with: "Good morning")?.missing == ["good", "morning"])
        #expect(SwipePractice.compare(String(repeating: "a", count: 4096), with: "Hello") == nil)
        #expect(SwipePractice.compare(String(repeating: "word ", count: 60), with: "Hello") == nil)
    }
}
