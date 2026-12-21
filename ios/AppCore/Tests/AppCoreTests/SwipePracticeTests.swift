import Foundation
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

    @Test func quickPracticeUsesExactlyEightExpectedWords() throws {
        let prompt = SwipePractice.prompt(for: .eightWords, completedPromptCount: 4)
        let result = try #require(SwipePractice.compare(prompt, with: prompt))
        #expect(result.total == 8)
        #expect(result.matched == 8)
        #expect(result.perfect)
        #expect(SwipePracticeSize.eightWords.targetWords == 8)
        #expect(SwipePracticeSize.hundredWords.targetWords == 100)
    }

    @Test func hundredWordPracticeAdvancesInFixedPromptChunksUntilGoal() throws {
        var expectedWords = 0
        var promptCount = 0
        while expectedWords < SwipePracticeSize.hundredWords.targetWords {
            let prompt = SwipePractice.prompt(for: .hundredWords, completedPromptCount: promptCount)
            expectedWords += try #require(SwipePractice.compare(prompt, with: prompt)).total
            promptCount += 1
        }
        #expect(promptCount > 1)
        #expect(expectedWords == 103)
        #expect(SwipePractice.prompt(for: .hundredWords, completedPromptCount: promptCount)
                == SwipePractice.prompts[promptCount % SwipePractice.prompts.count])
    }

    @Test func summaryAggregatesAccuracyTimeAndOptionalCorrectionsWithoutText() throws {
        let result = try #require(SwipePractice.compare("Hello world good morning hello world good", with: SwipePractice.quickPrompt))
        var summary = SwipePracticeSummary(keyboard: .personalFlow, size: .eightWords, manualCorrections: 0)
        summary.record(result, elapsedMilliseconds: 1_250)
        summary.recordManualCorrections(2)

        #expect(summary.expectedWords == 8)
        #expect(summary.matchedWords == 7)
        #expect(summary.errorCount == 1)
        #expect(summary.accuracyPercent == 87.5)
        #expect(summary.elapsedMilliseconds == 1_250)
        #expect(summary.manualCorrections == 2)

        var fairPass = SwipePracticeSummary(keyboard: .apple, size: .eightWords)
        fairPass.recordManualCorrections(5)
        #expect(fairPass.manualCorrections == nil)

        let encoded = try String(decoding: JSONEncoder().encode(summary), as: UTF8.self)
        #expect(!encoded.lowercased().contains("hello"))
        #expect(!encoded.contains("attempt"))
    }

    @Test func tapFixturesHaveEightWordsAndSeparateResults() throws {
        for size in [SwipePracticeSize.tapSpaces, .tapNearMisses, .tapProtected] {
            let prompt = SwipePractice.prompt(for: size, completedPromptCount: 0)
            let result = try #require(SwipePractice.compare(prompt, with: prompt))
            #expect(result.total == size.targetWords)
            #expect(result.perfect)
            #expect(size.tapInput != nil)
        }
        let protected = SwipePracticeSize.tapProtected.expectedPrompt
        let changed = try #require(SwipePractice.compare(protected.lowercased(), with: protected, caseSensitive: true))
        #expect(changed.changed == ["Keep", "API", "AB12", "ID42", "eBay"])
        let punctuation = try #require(SwipePractice.compare(protected + "!", with: protected, caseSensitive: true))
        #expect(!punctuation.perfect)
        var history = SwipePracticeHistory()
        var run = SwipePracticeSummary(keyboard: .gboard, size: .tapSpaces)
        run.record(try #require(SwipePractice.compare("Please send the final report before lunch today extra", with: SwipePracticeSize.tapSpaces.expectedPrompt)), elapsedMilliseconds: 100)
        history.append(run)
        #expect(history.totals(for: .gboard, size: .tapSpaces).extraWords == 1)
        #expect(history.totals(for: .gboard, size: .tapNearMisses).sessions == 0)
        #expect(history.totals(for: .swiftKey, size: .tapSpaces).sessions == 0)
        #expect(history.totals(for: .gboard, size: .eightWords).sessions == 0)
    }

    @Test func historyKeepsOnlyBoundedAggregatesAndTotalsAreSeparatedByLabel() throws {
        let defaultsName = "SwipePracticeTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }

        var history = SwipePracticeHistory()
        var apple = SwipePracticeSummary(keyboard: .apple, size: .eightWords)
        apple.record(try #require(SwipePractice.compare(SwipePractice.quickPrompt, with: SwipePractice.quickPrompt)), elapsedMilliseconds: 2_000)
        var personal = SwipePracticeSummary(keyboard: .personalFlow, size: .eightWords)
        personal.record(try #require(SwipePractice.compare("The blue notebook is on the table", with: SwipePractice.quickPrompt)), elapsedMilliseconds: 1_000)
        history.append(apple)
        history.append(personal)
        history.save(to: defaults)

        let loaded = SwipePracticeHistory.load(from: defaults)
        #expect(loaded == history)
        #expect(loaded.totals(for: .apple, size: .eightWords).accuracyPercent == 100)
        #expect(loaded.totals(for: .apple, size: .eightWords).averageRunSeconds == 2)
        #expect(loaded.totals(for: .personalFlow, size: .eightWords).accuracyPercent < 100)
        #expect(loaded.totals(for: .preUpgradeBaseline, size: .eightWords).sessions == 0)

        for _ in 0..<(SwipePracticeHistory.maximumSavedRuns + 3) { history.append(apple) }
        #expect(history.runs.count == SwipePracticeHistory.maximumSavedRuns)
        history.clear()
        #expect(history.runs.isEmpty)
    }
}
