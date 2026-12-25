import Foundation
import Testing
@testable import KeyboardCore

struct TypedCorrectionTests {
    private let field = UUID()

    private func doc(_ before: String) -> KeyboardDocument {
        .init(id: field, revision: 1, before: before, after: "", hasSelection: false)
    }

    private func taps(_ word: String, after prefix: String = "", context: TypedContext? = nil) throws -> TypedToken {
        var live = doc(prefix)
        var token: TypedToken?
        for ch in word {
            let next = try #require(TypedToken.recording(String(ch), before: live,
                                                        revision: live.revision + 1,
                                                        previous: token, context: context))
            token = next
            live = next.document
        }
        return try #require(token)
    }

    @Test func sentenceChangeLearnsOnlyTheWordThatChanged() throws {
        let your = try taps("your")
        let start = TypedContext(token: your, at: your.document, before: "your", revision: 6)
        let going = try taps("going", after: "your ", context: start)
        let next = TypedContext(token: going, at: going.document, before: "your going", revision: 12)
        let ending = try taps("to", after: "your going ", context: next)
        let line = "your going to"
        func evaluate(_ prefs: CorrectionPreferences? = nil, enabled: Bool = true) -> TypedCorrection? {
            TypedCorrection(token: ending, before: line, after: "", boundary: " ", sentence: enabled,
                            protected: [], preferences: prefs, ranking: nil)
        }
        let correction = try #require(evaluate())
        #expect(correction.edit == .init(typed: line, replacement: "you're going to"))
        #expect(correction.pair == .init(typed: "your", replacement: "you're"))
        #expect(evaluate(enabled: false) == nil)
        var prefs = CorrectionPreferences()
        prefs.recordUndo(typed: "your", replacement: "you're")
        #expect(evaluate(prefs) != nil)
        prefs.recordUndo(typed: "your", replacement: "you're")
        #expect(evaluate(prefs) == nil)
        #expect(evaluate(nil) != nil)
        let pasted = try taps("to", after: "your going ")
        #expect(TypedCorrection(token: pasted, before: line, after: "", boundary: " ",
                                sentence: true, protected: [], preferences: nil, ranking: nil) == nil)
    }

    @Test func doesNotCarryContextToAnotherCursor() throws {
        let token = try taps("your")
        let context = TypedContext(token: token, at: token.document, before: "your", revision: 6)
        let changed = try taps("going", after: "not your ", context: context)
        #expect(changed.preceding.isEmpty)
        let other = KeyboardDocument(id: UUID(), revision: 6, before: "your ", after: "", hasSelection: false)
        let first = try #require(TypedToken.recording("g", before: other, revision: 7, previous: nil, context: context))
        #expect(first.preceding.isEmpty)
        #expect(TypedContext(token: token, at: doc("your!"), before: "your!", revision: 7) == nil)
    }

    @Test func spacingPreferencesKeepTheirEntireReplacement() throws {
        let token = try taps("thankyou")
        var prefs = CorrectionPreferences()
        let rank = TapCorrection.Ranking(words: ["thank you"], confident: true)
        func evaluate(_ p: CorrectionPreferences) -> TypedCorrection? {
            TypedCorrection(token: token, before: token.literal, after: "", boundary: ".", sentence: true,
                            protected: [], preferences: p, ranking: rank)
        }
        #expect(evaluate(prefs)?.pair.replacement == "thank you")
        for _ in 0..<2 { prefs.recordUndo(typed: "thankyou", replacement: "thank you") }
        #expect(evaluate(prefs) == nil)
        prefs.accept(typed: "thankyou", replacement: "thank you")
        #expect(evaluate(prefs)?.edit.replacement == "thank you")
    }
}

extension TypedCorrectionTests {
    @Test func revisitOnlyANearbyUnambiguousSplitAtATrustedBoundary() throws {
        let first = try taps("comein")
        let carry = try #require(TypedContext(token: first, at: first.document, before: "comein",
                                               revision: 7, proposedSplit: "come in"))
        let next = try taps("the", after: "comein ", context: carry)
        func repair(_ token: TypedToken, protected: Set<String> = [], after: String = "",
                    level: CorrectionLevel = .balanced, enabled: Bool = true) -> TypedCorrection? {
            TypedCorrection(token: token, before: "comein the", after: after, boundary: " ",
                            sentence: enabled, protected: protected, preferences: nil, level: level, ranking: nil)
        }
        let decision = try #require(repair(next))
        #expect(decision.edit == .init(typed: "comein the", replacement: "come in the"))
        #expect(decision.pair == .init(typed: "comein", replacement: "come in"))
        #expect(repair(next, enabled: false) == nil)
        #expect(repair(next, level: .conservative) == nil)
        #expect(repair(next, protected: ["comein"]) == nil)
        #expect(repair(next, after: ".") == nil)
        let paste = try taps("the", after: "comein ")
        #expect(repair(paste) == nil)
        #expect(SentenceCorrection.confirmSplit("comein", as: "come in", next: "zebras",
            before: "comein zebras", after: "", boundary: " ", personalWords: []) == nil)
    }
}

extension TypedCorrectionTests {
    @Test func spaceCorrectsAWordTypedBetweenTwoOthers() throws {
        let token = try taps("teh")
        let rank = TapCorrection.Ranking(words: ["the"], confident: true)
        for after in ["", " cat", "\n"] {
            #expect(TypedCorrection(token: token, before: "teh", after: after, boundary: " ", sentence: true,
                                    protected: [], preferences: nil, ranking: rank)?.edit
                == .init(typed: "teh", replacement: "the"))
        }
    }

    @Test func wordsStartWhereAppleCorrectsThem() {
        for text in ["", "see ", "see\n", "(", "\"", "“", "this—", "this…", "this...", "😀", "❤️"] {
            #expect(TypedToken.wordMayStart(after: text), "\(text)")
        }
        for text in ["this", "this.", "this,", "...", "(...", "1...", "well-", "one/", "#", "@", "*", "5", "this:", "it'"] {
            #expect(!TypedToken.wordMayStart(after: text), "\(text)")
        }
    }

    /// Names, codes and slips get the same answer in the middle of a text as at its end.
    @Test func aWordInTheMiddleIsAsSafeAsOneAtTheEnd() {
        let words = ["okta", "Okta", "kynlee", "Xiu", "Jhon", "Heyy", "idx", "usr", "kwh", "api", "lmk", "teh", "wrold", "dont", "alot"]
        func answer(_ word: String, _ before: String, _ after: String) -> [String] {
            let found = TapCorrection.ranked(for: word, before: before + word, after: after, personalWords: ["kynlee"],
                                             isKnownWord: { TypingLexicon.frequency($0) != nil })
            return (found?.words ?? []) + [found?.confident == true ? "replaced" : "kept"]
        }
        for word in words {
            let end = answer(word, "go, ", "")
            for after in [" cat", " cat.", "\nNext", ")", "\"", ", then"] { #expect(answer(word, "go, ", after) == end, "\(word)\(after)") }
            for before in ["(", "\"", "“", "go—", "go😀"] {
                for after in ["", " cat"] {
                    let there = answer(word, before, after)
                    #expect(there == end || there == answer(word, "", ""), "\(before)\(word)\(after)")
                }
            }
            for after in ["cat", "5", "-2", "/etc", "@home", "_id", ".com", "=1"] {
                #expect(answer(word, "go, ", after) == ["kept"], "\(word)\(after)")
            }
            for before in ["go-", "go/", "go.", "a5", "@", "#", "`", "...", "x = {"] {
                #expect(answer(word, before, " cat") == ["kept"], "\(before)\(word)")
            }
        }
    }

    @Test func closingMarksEndAWord() {
        for text in ["\"whihc", "say \"see whihc", "(littel", "see (one littel"] {
            #expect(TypingBehavior.closesWord("\"", after: text) && TypingBehavior.closesWord(")", after: text), "\(text)")
        }
        for text in ["", "see ", "see 5", "run(littel", "f2(littel"] {
            #expect(!TypingBehavior.closesWord(")", after: text), "\(text)")
        }
        #expect(!TypingBehavior.closesWord("/", after: "theri") && !TypingBehavior.closesWord("-", after: "anotehr"))
    }

    @Test func returnCorrectsTheLastWord() throws {
        let token = try taps("teh")
        let rank = TapCorrection.Ranking(words: ["the"], confident: true)
        func edit(after: String) -> TapCorrection.Decision? {
            TypedCorrection(token: token, before: "teh", after: after, boundary: "\n", sentence: true,
                            protected: [], preferences: nil, ranking: rank)?.edit
        }
        #expect(edit(after: "") == .init(typed: "teh", replacement: "the"))
        #expect(edit(after: "\nnext") == nil)
        #expect(SentenceCorrection.completed(tokens: ["your", "welcome"], before: "your welcome", after: "",
                                             boundary: "\n", personalWords: [])?.replacement == "you're welcome")
    }
}
