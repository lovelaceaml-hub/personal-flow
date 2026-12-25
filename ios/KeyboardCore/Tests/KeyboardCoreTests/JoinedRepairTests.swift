import Testing
@testable import KeyboardCore

struct JoinedRepairTests {
    @Test func capitalizationAndMixedTypos() {
        for (typed, expected) in [
            ("Whatelse", "What else"), ("Whattime", "What time"),
            ("Howabout", "How about"), ("thenksfor", "thanks for"),
            ("thankyuo", "thank you"), ("goodmornign", "good morning")
        ] {
            let result = TapCorrection.decision(for: typed, before: typed, after: nil,
                isKnownWord: { TypingLexicon.frequency($0) != nil })
            #expect(result?.replacement == expected, "\(typed)")
        }
        // Several slips at once are only offered.
        for typed in ["whatels", "whatelze"] {
            let result = TapCorrection.ranked(for: typed, before: typed, after: nil,
                isKnownWord: { TypingLexicon.frequency($0) != nil })
            #expect(result?.words.first == "what else" && result?.confident == false, "\(typed)")
        }
        // Capitals inside a word are a name or a code.
        for typed in ["WhatElse", "WHATELSE", "SeeYouSoon"] {
            #expect(TapCorrection.ranked(for: typed, before: typed, after: nil,
                isKnownWord: { TypingLexicon.frequency($0) != nil }) == nil, "\(typed)")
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
        #expect(repair("allday", .conservative) == nil)
        #expect(repair("allday", .balanced) == "all day")
        #expect(repair("allday", .aggressive) == "all day")
        for level in CorrectionLevel.allCases {
            #expect(repair("Whatelse", level) == "What else")
            #expect(repair("notebook", level) == nil)
        }
    }

    @Test func everydayLongPhrasesAndMixedErrors() {
        let cases = [
            ("whatareyou", "what are you"), ("Whatdoyou", "What do you"),
            ("thankyouverymuch", "thank you very much"), ("Seeyousoon", "See you soon"),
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
