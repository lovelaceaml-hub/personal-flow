import Foundation
import Testing
@testable import KeyboardCore

@Suite("Conservative tap correction")
struct TapCorrectionTests {
    private let known: Set<String> = ["the", "don't", "good", "hello", "hell", "world", "morning", "address"]
    private func isKnown(_ word: String) -> Bool { known.contains(word) }

    private func decide(_ typed: String, before: String? = nil, after: String? = nil,
                        personal: Set<String> = []) -> TapCorrection.Decision? {
        TapCorrection.decision(for: typed, before: before ?? typed, after: after,
                               personalWords: personal, isKnownWord: isKnown)
    }

    @Test func certainCommonTyposWinEvenWhenSourceIsInVocabulary() {
        #expect(decide("teh") == .init(typed: "teh", replacement: "the"))
        #expect(decide("dont") == .init(typed: "dont", replacement: "don't"))
        #expect(decide("don’t") == nil)
        #expect(TapCorrection.decision(for: "teh", before: "teh", after: nil,
                                       personalWords: [], isKnownWord: isKnown)
            == .init(typed: "teh", replacement: "the"))
        #expect(TapCorrection.ranked(for: "Teh", before: "Teh", after: nil, automaticInitial: true,
                                     isKnownWord: isKnown)?.words.first == "The")
        #expect(decide("Teh", before: "Well Teh") == nil)
    }

    @Test func repairsSwappedDoubledAndNeighborKeys() {
        #expect(decide("wrold")?.replacement == "world")
        #expect(decide("helllo")?.replacement == "hello")
        #expect(decide("gppd")?.replacement == "good")
        #expect(TapCorrection.decision(for: "hime", before: "hime", after: nil, isKnownWord: { ["home", "hike"].contains($0) })?.replacement == "home")
        #expect(TapCorrection.decision(for: "wrold", before: "wrold", after: nil, isKnownWord: { $0 == "wrold" }) == nil)
        #expect(decide("something") == nil)
    }

    @Test func anExtraKeyIsRemovedAndARealWordStays() {
        #expect(decide("hellox")?.replacement == "hello")
        #expect(decide("hell") == nil)
        // "Help" and "hello" are equally close, so both are offered.
        let either = TapCorrection.ranked(for: "helo", before: "helo", after: nil, isKnownWord: isKnown)?.words.prefix(2)
        #expect(Set(either ?? []) == ["help", "hello"])
        #expect(decide("helloo")?.replacement == "hello")
    }

    @Test func phraseSuggestionsStopAtLineBoundaries() {
        for end in ["\n", "\r\n", "\n\n", "\n  "] {
            #expect(TapCorrection.phraseCompletion(before: "As soon" + end, enabled: true) == nil)
        }
    }

    @Test func protectsPersonalWordsNamesURLsEmailsAndNumbers() {
        #expect(decide("wrold", personal: ["wrold"]) == nil)
        #expect(decide("Wrold") == nil)
        #expect(decide("Wrold", before: "Hi. Wrold") == nil)
        #expect(decide("Wrold", before: "Hello Wrold") == nil)
        #expect(decide("Teh", before: "Teh", personal: ["teh"]) == nil)
        #expect(decide("WROLD") == nil)
        #expect(decide("teh", before: "https://teh") == nil)
        #expect(decide("teh", before: "me@teh") == nil)
        #expect(decide("1234") == nil)
        #expect(decide("teh", before: "teh", after: ".com") == nil)
        #expect(decide("teh", before: "the") == nil)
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
