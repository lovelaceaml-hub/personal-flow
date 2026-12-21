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

@Suite("Combined typing mistakes")
struct CombinedTapCorrectionTests {
    private func rank(_ word: String, prefix: String = "", after: String = "",
                      supplied: [String] = [], personal: Set<String> = [],
                      level: CorrectionLevel = .balanced) -> TapCorrection.Ranking? {
        TapCorrection.ranked(for: word, before: prefix + word, after: after, candidates: supplied,
                             personalWords: personal, level: level, isKnownWord: { TypingLexicon.frequency($0) != nil })
    }

    @Test func doubledTapAndAdjacentKeyNeedNoSystemGuess() {
        for (source, expected) in [("ssyill", "still"),
                                   ("wprkingg", "working"), ("rrwally", "really"),
                                   ("tommorow", "tomorrow"), ("alrreadyy", "already"),
                                   ("pleaasee", "please"), ("worrldd", "world")] {
            let result = rank(source)
            #expect(result?.words.first == expected, "\(source) suggested \(result?.words ?? [])")
            #expect(result?.confident == true, "\(source)")
        }
        let live = rank("ssyill", prefix: "The kitchen light ", supplied: ["skill", "spill"])
        #expect(live?.words.first == "still")
        #expect(live?.confident == true)
        #expect(rank("ssyill", level: .conservative)?.confident == false)
        #expect(rank("ssyill", level: .aggressive)?.confident == true)
    }

    @Test func commonMissingLettersAndNeighbors() {
        for (source, expected) in [("wrld", "world"), ("shoukd", "should"),
                                   ("woekibg", "working"),
                                   ("prettt", "pretty"), ("wprkibg", "working")] {
            let result = rank(source)
            #expect(result?.words.first == expected, "\(source) suggested \(result?.words ?? [])")
            #expect(result?.confident == true, "\(source)")
        }
    }

    @Test func tracksAutomaticCapitalsWithoutChangingManualNames() {
        for (source, expected) in [("Ssyill", "Still"), ("Wrold", "World"), ("Shoukd", "Should"), ("Wprkibg", "Working")] {
            let automatic = TapCorrection.ranked(for: source, before: source, after: "",
                automaticInitial: true, isKnownWord: { TypingLexicon.frequency($0) != nil })
            #expect(automatic?.confident == true)
            #expect(automatic?.words.first == expected)
            #expect(rank(source)?.confident != true)
        }
        #expect(rank("thnk")?.confident != true)
        #expect(rank("dimmer") == nil)
        #expect(rank("dsying")?.confident != true)
        #expect(rank("konher")?.confident == false)
        let uncertain = rank("detvice")
        #expect(uncertain?.confident == false)
        let choices = Set(uncertain?.words ?? [])
        #expect(choices.isSuperset(of: ["device", "service"]))
    }

    @Test func protectsPersonalWordsAndAmbiguousContexts() {
        for word in ["still", "skill", "spill", "SSYILL", "sSyill", "hellox", "hell", "zzzzzz"] {
            #expect(rank(word)?.confident != true)
        }
        for prefix in ["https://", "@", "user@", "foo_", "let code = ", "`"] {
            #expect(rank("ssyill", prefix: prefix)?.confident != true)
        }
        #expect(rank("ssyill", after: ".com") == nil)
        #expect(rank("ssyill", personal: ["ssyill"]) == nil)
        #expect(rank("Ssyill", prefix: "Hi ") == nil)
        #expect(rank("ssyill", after: "er") == nil)
    }

    @Test func manualCleanupUsesTheSameEvidence() {
        let text = "the keyboard ssyill isn't wprkingg"
        #expect(QuickTextEdit.cleanUp.apply(to: text) == "The keyboard still isn't working")
    }
}
