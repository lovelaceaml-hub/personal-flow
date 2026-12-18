import Testing
@testable import KeyboardCore

struct JoinedRepairTests {
    @Test func capitalizationAndMixedTypos() {
        for (typed, expected) in [
            ("Whatelse", "What else"), ("WhatElse", "What else"),
            ("WHATELSE", "WHAT ELSE"), ("Whattime", "What time"),
            ("Howabout", "How about"), ("whatels", "what else"),
            ("whatelze", "what else"), ("thenksfor", "thanks for"),
            ("thankyuo", "thank you"), ("goodmornign", "good morning")
        ] {
            let result = TapCorrection.decision(for: typed, before: typed, after: nil,
                isKnownWord: { TypingLexicon.frequency($0) != nil })
            #expect(result?.replacement == expected)
        }
    }

    @Test func strongSingleWordBeatsTheoreticalSplit() {
        for (typed, expected) in ["mtoher": "mother", "ponits": "points", "anoher": "another",
                                  "anuone": "anyone", "lonher": "longer"] {
            #expect(TapCorrection.decision(for: typed, before: typed, after: nil,
                    isKnownWord: { TypingLexicon.frequency($0) != nil })?.replacement == expected)
        }
    }

    @Test func levelsChangeEvidenceRequiredForAutomaticEdits() {
        func repair(_ word: String, _ level: CorrectionLevel) -> String? {
            TapCorrection.decision(for: word, before: word, after: nil, level: level,
                                   isKnownWord: { TypingLexicon.frequency($0) != nil })?.replacement
        }
        #expect(repair("whatelze", .conservative) == nil)
        #expect(repair("whatelze", .balanced) == "what else")
        #expect(repair("allday", .balanced) == nil)
        #expect(repair("allday", .aggressive) == "all day")
        for level in CorrectionLevel.allCases {
            #expect(repair("Whatelse", level) == "What else")
            #expect(repair("notebook", level) == nil)
        }
    }

    @Test func everydayLongPhrasesAndMixedErrors() {
        let cases = [
            ("whatareyou", "what are you"), ("WhatDoYou", "What do you"),
            ("thankyouverymuch", "thank you very much"), ("SeeYouSoon", "See you soon"),
            ("imontheway", "I'm on the way"), ("whatelze", "what else"),
            ("goodmorniing", "good morning"), ("woukd", "would")
        ]
        for (typed, expected) in cases {
            let result = TapCorrection.decision(for: typed, before: typed, after: nil,
                isKnownWord: { TypingLexicon.frequency($0) != nil })
            #expect(result?.replacement == expected, "\(typed)")
        }
    }

    @Test func protectsIdentifiersAndPersonalWords() {
        for typed in ["myWhatElse", "www.whatelse", "user@whatelse", "what_else", "notebook"] {
            #expect(TapCorrection.decision(for: typed, before: typed, after: nil,
                isKnownWord: { TypingLexicon.frequency($0) != nil }) == nil)
        }
        #expect(TapCorrection.decision(for: "whatelse", before: "whatelse", after: nil,
            personalWords: ["whatelse"], isKnownWord: { _ in false }) == nil)
    }
}
