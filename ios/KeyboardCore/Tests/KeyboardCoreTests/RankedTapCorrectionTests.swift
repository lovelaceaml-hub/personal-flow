import Testing
@testable import KeyboardCore

@Suite("Ranked tap correction")
struct RankedTapCorrectionTests {
    @Test func correctsCommonEditsAndSentenceStart() {
        let pairs = [
            ("ovbiously", "obviously"), ("reducndancy", "redundancy"),
            ("enahncing", "enhancing"), ("recieving", "receiving"),
            ("mispelled", "misspelled"), ("Obviosly", "Obviously"),
            ("helo", "hello"), ("helloo", "hello")
        ]
        for (typed, expected) in pairs {
            let target = expected.lowercased()
            let result = TapCorrection.decision(
                for: typed, before: typed, after: nil, candidates: [target],
                isKnownWord: { $0 == target }
            )
            #expect(result?.replacement == expected)
        }
    }

    @Test func actualLexiconCorrectsRegressionWords() {
        for (typed, expected) in [
            ("ovbiously", "obviously"), ("reducndancy", "redundancy"),
            ("enahncing", "enhancing"), ("recieving", "receiving"),
        ] {
            let result = TapCorrection.decision(for: typed, before: typed, after: nil,
                isKnownWord: { TypingLexicon.frequency($0) != nil })
            #expect(result?.replacement == expected)
        }
        let split = TapCorrection.decision(for: "alot", before: "alot", after: nil,
            isKnownWord: { _ in true })
        #expect(split?.replacement == "a lot")
    }

    @Test func preservesProtectedInput() {
        for (typed, before, after) in [
            ("wrold", "wrold", nil as String?),
            ("wrold", "/tmp/wrold", nil),
            ("wrold", "user@wrold", nil),
            ("wrold", "wrold", ".com"),
            ("Wrold", "Wrold", nil)
        ] {
            let personal: Set<String> = before == "wrold" && after == nil ? ["wrold"] : []
            #expect(TapCorrection.decision(for: typed, before: before, after: after,
                candidates: ["world"], personalWords: personal, isKnownWord: { $0 == "world" }) == nil)
        }
    }

    @Test func suggestionsShareTheCorrectionRanking() {
        let known: (String) -> Bool = { $0 == "receiving" }
        let decision = TapCorrection.decision(for: "recieving", before: "recieving", after: nil,
            candidates: ["receiving"], isKnownWord: known)
        let suggestions = KeyboardPredictions.suggestionWords(
            for: "recieving", before: "recieving", capitalized: false, vocabulary: [], corrections: [],
            correctionsForPrefix: {
                TapCorrection.ranked(for: "recieving", before: "recieving", after: nil,
                    candidates: ["receiving"], isKnownWord: known)?.words ?? []
            }, guesses: { ["receiving", "deceiving"] }, completions: { [] })
        #expect(suggestions.first == decision?.replacement)
        #expect(suggestions.first == "receiving")
    }
}
