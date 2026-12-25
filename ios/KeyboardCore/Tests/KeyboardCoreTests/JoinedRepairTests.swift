import Testing
@testable import KeyboardCore

struct JoinedRepairTests {
    @Test func capitalizationAndMixedTypos() {
        for (typed, expected) in [
            ("Whatelse", "What else"), ("Whattime", "What time"),
            ("Howabout", "How about"), ("thenksfor", "thanks for"),
            ("thankyuo", "thank you"), ("goodmornign", "good morning"),
            ("whatelze", "what else")
        ] {
            let result = TapCorrection.decision(for: typed, before: typed, after: nil,
                isKnownWord: { TypingLexicon.frequency($0) != nil })
            #expect(result?.replacement == expected, "\(typed)")
        }
        // Too many slips to change it without asking.
        let offered = TapCorrection.ranked(for: "whatels", before: "whatels", after: nil, isKnownWord: { TypingLexicon.frequency($0) != nil })
        #expect(offered?.words.first == "what else" && offered?.confident == false)
        // Capitals inside a word are a name or a code. Two long words are offered, never changed.
        for (typed, offer) in [("WhatElse", "What else"), ("WHATELSE", "WHAT ELSE"), ("SeeYouSoon", nil)] {
            let result = TapCorrection.ranked(for: typed, before: typed, after: nil,
                isKnownWord: { TypingLexicon.frequency($0) != nil })
            #expect(result?.words.first == offer && result?.confident != true, "\(typed)")
        }
    }

    @Test func strongSingleWordBeatsTheoreticalSplit() {
        for (typed, expected) in ["mtoher": "mother", "anoher": "another",
                                  "anuone": "anyone", "lonher": "longer"] {
            #expect(TapCorrection.decision(for: typed, before: typed, after: nil,
                    isKnownWord: { TypingLexicon.frequency($0) != nil })?.replacement == expected)
        }
        // A first word can be a name, so a rarer repair is only offered there.
        for (before, confident) in [("two ", true), ("", false)] {
            let result = TapCorrection.ranked(for: "ponits", before: before + "ponits", after: nil,
                                              isKnownWord: { TypingLexicon.frequency($0) != nil })
            #expect(result?.words.first == "points" && result?.confident == confident)
        }
    }

    @Test func levelsChangeEvidenceRequiredForAutomaticEdits() {
        func repair(_ word: String, _ level: CorrectionLevel) -> String? {
            TapCorrection.decision(for: word, before: word, after: nil, level: level,
                                   isKnownWord: { TypingLexicon.frequency($0) != nil })?.replacement
        }
        #expect(repair("wrold", .conservative) == nil)
        #expect(repair("wrold", .balanced) == "world")
        for kind in [TypingDecoder.Kind.listed, .accepted, .name, .unknown] {
            let margins = CorrectionLevel.allCases.map { (level: $0, margin: TypingDecoder.margin(kind, $0) ?? .infinity) }
            func margin(_ level: CorrectionLevel) -> Float { margins.first { $0.level == level }!.margin }
            #expect(margin(.conservative) > margin(.balanced) && margin(.balanced) > margin(.aggressive))
        }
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
