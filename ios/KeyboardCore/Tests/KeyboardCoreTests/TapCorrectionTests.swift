import Foundation
import Testing
@testable import KeyboardCore

@Suite("Conservative tap correction")
struct TapCorrectionTests {
    private let known: Set<String> = ["the", "don't", "good", "hello", "world", "morning", "address"]
    private func isKnown(_ word: String) -> Bool { known.contains(word) }

    private func decide(_ typed: String, before: String? = nil, after: String? = nil,
                        candidates: [String], personal: Set<String> = []) -> TapCorrection.Decision? {
        TapCorrection.decision(for: typed, before: before ?? typed, after: after,
                               candidates: candidates, personalWords: personal, isKnownWord: isKnown)
    }

    @Test func certainCommonTyposWinEvenWhenSourceIsInVocabulary() {
        #expect(decide("teh", candidates: ["the"]) == .init(typed: "teh", replacement: "the"))
        #expect(decide("dont", candidates: ["don't"]) == .init(typed: "dont", replacement: "don't"))
        #expect(decide("don’t", candidates: ["don't"]) == nil)
        #expect(TapCorrection.decision(for: "teh", before: "teh", after: nil,
                                       personalWords: [], isKnownWord: isKnown)
            == .init(typed: "teh", replacement: "the"))
        #expect(TapCorrection.ranked(for: "Teh", before: "Teh", after: nil, automaticInitial: true,
                                     isKnownWord: isKnown)?.words.first == "The")
        #expect(decide("Teh", before: "Well Teh", candidates: ["the"]) == nil)
    }

    @Test func acceptsOnlyUnambiguousKnownNearbyOrRepeatedKeyTypos() {
        #expect(decide("wrold", candidates: ["world"])?.replacement == "world")
        #expect(decide("helllo", candidates: ["hello"])?.replacement == "hello")
        #expect(decide("gppd", candidates: ["good"])?.replacement == "good")
        #expect(TapCorrection.decision(for: "hime", before: "hime", after: nil, candidates: ["home", "hike"], isKnownWord: { ["home", "hike"].contains($0) }) == nil)
        #expect(TapCorrection.decision(for: "wrold", before: "wrold", after: nil, isKnownWord: { $0 == "wrold" }) == nil)
        #expect(decide("something", candidates: ["morning"]) == nil)
    }

    @Test func onlyTheEditedKeyMayJustifyARepeatCorrection() {
        #expect(decide("hellox", candidates: ["hello"]) == nil)
        #expect(decide("hell", candidates: ["hello"]) == nil)
        // "Help" and "hello" are equally close, so both are offered.
        let either = TapCorrection.ranked(for: "helo", before: "helo", after: nil, isKnownWord: isKnown)?.words.prefix(2)
        #expect(Set(either ?? []) == ["help", "hello"])
        #expect(decide("helloo", candidates: ["hello"])?.replacement == "hello")
    }

    @Test func phraseSuggestionsStopAtLineBoundaries() {
        for end in ["\n", "\r\n", "\n\n", "\n  "] {
            #expect(TapCorrection.phraseCompletion(before: "As soon" + end, enabled: true) == nil)
        }
    }

    @Test func protectsPersonalWordsNamesURLsEmailsAndNumbers() {
        #expect(decide("wrold", candidates: ["world"], personal: ["wrold"]) == nil)
        #expect(decide("Wrold", candidates: ["world"]) == nil)
        #expect(decide("Wrold", before: "Hi. Wrold", candidates: ["world"]) == nil)
        #expect(decide("Wrold", before: "Hello Wrold", candidates: ["world"]) == nil)
        #expect(decide("Teh", before: "Teh", candidates: ["the"], personal: ["teh"]) == nil)
        #expect(decide("WROLD", candidates: ["world"]) == nil)
        #expect(decide("teh", before: "https://teh", candidates: ["the"]) == nil)
        #expect(decide("teh", before: "me@teh", candidates: ["the"]) == nil)
        #expect(decide("1234", candidates: ["12345"]) == nil)
        #expect(decide("teh", before: "teh", after: ".com", candidates: ["the"]) == nil)
        #expect(decide("teh", before: "the", candidates: ["the"]) == nil)
    }

    @Test func onlyAllowsBoundaryContextAndPhraseExpansionWhenEnabled() {
        #expect(TapCorrection.phraseCompletion(before: "As soon ") == nil)
        #expect(TapCorrection.phraseCompletion(before: "As soon ", enabled: true)
            == .init(typed: "As soon", replacement: "As soon as possible"))
        #expect(TapCorrection.phraseCompletion(before: "as soon as ", enabled: true) == nil)
        #expect(TapCorrection.phraseCompletion(before: "Hi.\nLooking forward ", enabled: true)
            == .init(typed: "Looking forward", replacement: "Looking forward to seeing"))
    }
}
