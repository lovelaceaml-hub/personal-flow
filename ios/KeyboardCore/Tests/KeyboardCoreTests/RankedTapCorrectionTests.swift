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
            for: "recieving", before: "recieving", capitalized: false, index: nil, corrections: [],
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

    @Test func shortFirstWordIsCorrectedUnderAnAutomaticCapital() {
        for (source, expected) in [("Hte", "The"), ("Yuo", "You"), ("Jsut", "Just"), ("Waht", "What")] {
            let known: (String) -> Bool = { TypingLexicon.frequency($0) != nil }
            let automatic = TapCorrection.ranked(for: source, before: source, after: "",
                automaticInitial: true, isKnownWord: known)
            #expect(automatic?.words.first == expected && automatic?.confident == true, "\(source)")
            // A capital the person typed can be a name.
            #expect(rank(source)?.confident != true, "\(source)")
            // So can a word the checker knows with its capital.
            #expect(TapCorrection.ranked(for: source, before: source, after: "", automaticInitial: true,
                isKnownWord: { $0 == source || known($0) }) == nil, "\(source)")
        }
    }

    @Test func shortFirstWordThatMayBeANameStays() {
        for source in ["Jhon", "Kye", "Heyy", "Hiit", "Sige"] {
            #expect(TapCorrection.ranked(for: source, before: source, after: "", automaticInitial: true,
                isKnownWord: { TypingLexicon.frequency($0) != nil })?.confident != true, "\(source)")
        }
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

@Suite("Correct words stay as typed")
struct KeptWordTests {
    /// Stands in for the system checker: it knows rare words and some names
    /// only with a capital, and always has a guess.
    private func rank(_ word: String, before prefix: String = "", guesses: [String] = [], names: Set<String> = [],
                      level: CorrectionLevel = .balanced, automatic: Bool = false) -> TapCorrection.Ranking? {
        TapCorrection.ranked(for: word, before: prefix + word, after: "", candidates: guesses, level: level,
                             automaticInitial: automatic) {
            TypingLexicon.frequency($0) != nil || guesses.contains($0) || names.contains($0)
        }
    }

    @Test func rareGuessesAreOfferedAndNeverApplied() {
        for (typed, guess) in [("canva", "canna"), ("strava", "strata"), ("vercel", "tercel"), ("okta", "okra"),
                               ("prn", "pen"), ("npi", "bpi"), ("porque", "torque"), ("esta", "seta")] {
            for level in CorrectionLevel.allCases {
                #expect(rank(typed, before: "we use ", guesses: [guess], level: level)?.confident != true, "\(typed)")
            }
        }
        #expect(rank("definately", guesses: ["definitely"])?.confident == true)
        #expect(rank("embarass", guesses: ["embarrass"])?.words.first == "embarrass")
    }

    @Test func namesTheCheckerKnowsOnlyWithACapital() {
        for (name, guess) in [("Matteo", "matter"), ("Pinterest", "interest"), ("Garmin", "farming"), ("Ami", "am")] {
            for level in CorrectionLevel.allCases {
                #expect(rank(name, guesses: [guess], names: [name], level: level, automatic: true) == nil)
                #expect(rank(name, before: "I met ", guesses: [guess], names: [name], level: level) == nil)
            }
        }
    }

    @Test func missingApostrophes() {
        for (typed, expected) in [("im", "I'm"), ("thats", "that's"), ("whats", "what's"), ("theres", "there's"),
                                  ("cant", "can't"), ("hes", "he's"), ("shes", "she's"), ("weve", "we've"),
                                  ("itll", "it'll"), ("shouldve", "should've"), ("Theyll", "They'll"), ("Im", "I'm")] {
            let result = rank(typed)
            #expect(result?.words.first == expected)
            #expect(result?.confident == true, "\(typed)")
        }
        #expect(rank("Im", before: "Hi ")?.words.first == "I'm")
        #expect(rank("IM", before: "Send an ")?.confident != true)
        #expect(rank("Thats", before: "Meet ")?.confident != true)
        for (typed, expected) in [("wont", "won't"), ("youd", "you'd"), ("Whos", "Who's"), ("heres", "here's")] {
            let result = rank(typed)
            #expect(result?.words.first == expected)
            #expect(result?.confident == true, "\(typed)")
        }
        for (typed, expected) in [("lets", "let's"), ("ill", "I'll"), ("id", "I'd"),
                                  ("well", "we'll"), ("were", "we're"), ("shed", "she'd")] {
            let result = rank(typed, before: "so ")
            #expect(result?.words == [expected])
            #expect(result?.confident == false, "\(typed)")
        }
    }

    @Test func aDifferentWordIsNotASlipInAMissingSpace() {
        #expect(rank("cowork", before: "we ")?.confident != true)
        #expect(rank("cuando", before: "de ")?.confident != true)
        #expect(rank("whatelze")?.words.first == "what else")
        #expect(rank("onthewayy")?.words.first == "on the way")
    }

    @Test func aSymbolProtectsItsOwnWordOnly() {
        for prefix in ["Love you <3 ", "and/or ", "a -> b ", "me@example.com ", "#fun "] {
            #expect(rank("teh", before: prefix)?.confident == true, "\(prefix)")
        }
        for prefix in ["/tmp/", "`", "Run `make ", "let x = ", "{ ", "<b ", "foo_", "#", "www."] {
            #expect(rank("teh", before: prefix)?.confident != true, "\(prefix)")
        }
        #expect(SentenceCorrection.completed(tokens: ["your", "going", "to"], before: "Fun <3. your going to", after: nil,
                                             boundary: "\n", personalWords: [])?.replacement == "you're going to")
        #expect(JoinedWords.candidates("thankyou", before: "me <3 thankyou", after: nil, personalWords: [],
                                       level: .balanced).first?.certain == true)
    }
}
