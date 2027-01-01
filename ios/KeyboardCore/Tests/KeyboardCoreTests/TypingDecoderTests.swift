import Foundation
import Testing
@testable import KeyboardCore

struct TypingDecoderTests {
    private let decoder = TypingDecoder(tree: .shared)

    private func best(_ typed: String, after previous: String? = nil) -> String? {
        decoder.readings(TouchModel.taps(WordTree.letters(typed)!, evidence: []), after: previous).first?.text
    }

    /// The best reading and how far it is ahead of what was typed.
    private func lead(_ typed: String, after previous: String? = nil) -> Float {
        let taps = TouchModel.taps(WordTree.letters(typed)!, evidence: [])
        return (decoder.readings(taps, after: previous).first?.score ?? -.infinity) - decoder.literal(typed, taps, after: previous)
    }

    @Test func oneSearchCoversEveryKindOfSlip() {
        for (typed, previous, meant) in [
            ("teh", nil, "the"), ("hte", "is", "the"), ("alll", nil, "all"), ("lunc", "for", "lunch"),
            ("becuase", nil, "because"), ("tomprrow", nil, "tomorrow"), ("letme", nil, "let me"),
            ("lerme", nil, "let me"), ("pleasecallme", nil, "please call me"), ("dont", "i", "don't")
        ] as [(String, String?, String)] {
            #expect(best(typed, after: previous) == meant, "\(typed)")
        }
    }

    @Test func aGoodWordIsItsOwnBestReading() {
        for word in ["home", "days", "form", "he", "or", "suitcase", "kids"] {
            #expect(best(word) == word, "\(word)")
        }
        #expect(best("were", after: "they") == "were")
    }

    @Test func anUnknownNameStaysAhead() {
        for name in ["okonkwo", "tavish", "zubair", "ngozi", "strava", "okta", "figma", "porque"] {
            #expect(lead(name) < 0, "\(name)")
        }
        #expect(lead("teh") > 3)
    }

    @Test func aTapBetweenTwoKeysCountsForBoth() {
        // The finger lands near the edge of S toward A.
        let clear = [("s", 0.0), ("n", 0.0), ("d", 0.0)], unsure = [("s", -0.45), ("n", 0.0), ("d", 0.0)]
        func score(_ taps: [(String, Double)]) -> Float {
            let evidence = taps.map { TouchEvidence(letter: $0.0, x: $0.1, y: 0) }
            let made = TouchModel.taps(WordTree.letters("snd")!, evidence: evidence)
            return decoder.readings(made, after: nil, limit: 20).first { $0.text == "and" }!.score - decoder.literal("snd", made, after: nil)
        }
        #expect(score(unsure) > score(clear) + 2)
    }

    @Test func readingsDoNotDependOnHowManyCameBefore() {
        // The table of places grows and is used again for every tap.
        let long = "pleasecallmewhenyougethome", first = best(long)
        #expect(first == "please call me when you get home")
        _ = best("teh")
        #expect(best(long) == first)
    }

    /// What Space would do, and what the bar would offer.
    private func rank(_ word: String, before: String = "", after: String = "") -> TapCorrection.Ranking? {
        TapCorrection.ranked(for: word, before: before + word, after: after,
                             isKnownWord: { TypingLexicon.frequency($0) != nil })
    }

    @Test("A word that is right without its apostrophe changes only when the word before makes it certain")
    func realWordsAreOffered() {
        for (typed, offer) in [("wont", "won't"), ("ill", "I'll"), ("lets", "let's"), ("were", "we're"), ("its", "it's"), ("well", "we'll")] {
            let result = rank(typed, before: "so ")
            #expect(result?.confident != true, "\(typed)")
            if typed != "well" { #expect(result?.words.contains(offer) == true, "\(typed)") }
        }
        #expect(rank("wont", before: "I ")?.confident == true)
        #expect(rank("cant", before: "so ")?.confident == true)
    }

    @Test func obviousMissesAreFixedWithoutGuessingBetweenCloseWords() {
        for (typed, expected) in [("quuet", "quiet"), ("thw", "the"), ("becuase", "because"), ("goign", "going")] {
            let result = rank(typed)
            #expect(result?.confident == true && result?.words.first == expected, "\(typed)")
        }
        #expect(rank("ssimmer")?.confident != true)
        #expect(rank("wht")?.confident != true)
        #expect(rank("npther")?.confident != true)
    }

    @Test func missingSpacesArePutBack() {
        for (typed, meant) in [
            ("thankyou", "thank you"), ("howareyou", "how are you"), ("goodmorning", "good morning"), ("inthe", "in the"),
            ("canyou", "can you"), ("onmyway", "on my way"), ("letmeknow", "let me know"), ("alot", "a lot"),
            ("ithink", "I think"), ("iwant", "I want"), ("imgoing", "I'm going"), ("thisis", "this is"), ("alittle", "a little"),
            ("havea", "have a"), ("rightnow", "right now"), ("calltomorrow", "call tomorrow"), ("atnoon", "at noon"),
            ("yourhelp", "your help"), ("talkafterlunch", "talk after lunch"),
            ("iwould", "I would"), ("ilove", "I love"), ("iam", "I am"), ("needto", "need to"), ("afew", "a few"), ("witha", "with a"),
            ("allday", "all day")
        ] {
            let result = rank(typed, before: "Hello ")
            #expect(result?.words.first == meant && result?.confident == true, "\(typed)")
        }
        // Two ways to space the same letters, or two words that are as likely: the bar asks.
        for typed in ["thesea", "gathrr", "interet", "becomea"] { #expect(rank(typed)?.confident == false, "\(typed)") }
        // The letters as typed make two common words, so another word is only offered.
        for typed in ["thata", "toher"] { #expect(rank(typed)?.confident == false, "\(typed)") }
        // Offered first, whether or not Space puts it in.
        for (typed, meant) in [("sendthefile", "send the file"), ("theupdatedfile", "the updated file"), ("keyboardswork", "keyboards work"),
                               ("leaveearly", "leave early"), ("ontheway", "on the way"), ("worktoday", "work today")] {
            #expect(rank(typed, before: "Hello ")?.words.first == meant, "\(typed)")
        }
        // Another slip besides the missing space.
        for (typed, meant) in [("keybordswork", "keyboards work"), ("onthewayy", "on the way"), ("calltomorow", "call tomorrow")] {
            #expect(rank(typed)?.words.contains(meant) == true, "\(typed)")
        }
    }

    @Test func wordsMadeOfTwoWordsStay() {
        for word in ["today", "someone", "already", "into", "everyday", "therapist", "cannot", "whatever", "notebook", "waterfall",
                     "housework", "birthplace", "motherboard", "newsstand", "watchtower", "clubhouse", "timetable"] {
            #expect(rank(word, before: "the ")?.confident != true, "\(word)")
        }
    }

    @Test func aHandleOfThreeWordsStays() {
        #expect(rank("tacotuesdayking", before: "his handle is ")?.confident != true)
        #expect(rank("thankyouverymuch")?.confident == true)
    }

    @Test func savedAndLearnedWordsStayAndAreNeverPutIn() {
        func rank(_ word: String, _ personal: Set<String>) -> TapCorrection.Ranking? {
            TapCorrection.ranked(for: word, before: "ask " + word, after: "", personalWords: personal,
                                 isKnownWord: { TypingLexicon.frequency($0) != nil })
        }
        // Saved or learned: it stays as typed, and nothing is offered instead of it.
        #expect(rank("teh", ["teh"]) == nil)
        #expect(rank("wrold", ["wrold"]) == nil)
        // A slip that is closest to a saved word is not replaced, by that word or by the next best one.
        let near = rank("gracr", ["grace"])
        #expect(near?.confident != true && near?.words.contains("grace") != true)
        #expect(rank("wrold", [])?.words.first == "world")
        #expect(rank("wrold", ["grace"])?.confident == true)
    }

    @Test("A word is likelier after the words it often follows, and rarer after the others")
    func wordPairs() throws {
        let tree = WordTree(words: [("the", 7), ("tea", 5), ("cup", 5)], pairs: "<s>\t0\n<s> the\t-0.5\ncup\t-1\ncup tea\t-0.3\ncup saucer\t-0.2\n")
        let tea = try #require(tree.id("tea")), the = try #require(tree.id("the"))
        func chance(_ word: Int32, _ previous: String?) -> Double { Double(tree.likelihood(word, after: tree.place(after: previous))) / log(10) }
        #expect(abs(chance(tea, "cup") - -0.3) < 0.001)
        #expect(abs(chance(the, "cup") - -3) < 0.001)
        #expect(abs(chance(the, nil) - -0.5) < 0.001)
        // Only its own frequency counts after a word without pairs, or one that no list has.
        for previous in ["the", "zorblat"] { #expect(abs(chance(tea, previous) - -4) < 0.001) }
    }

    @Test("A first word that no list has may be a name")
    func namesAsFirstWords() {
        // The checker knows one of them, with its capital.
        for name in ["Okta", "Oura", "Publix", "Kynlee", "Xiu", "Zubair", "Niamh", "Itzel"] {
            for typed in [name, name.lowercased()] {
                let result = TapCorrection.ranked(for: typed, before: typed, after: "", automaticInitial: true,
                                                  isKnownWord: { TypingLexicon.frequency($0) != nil || $0 == "Publix" })
                #expect(result?.confident != true, "\(typed)")
            }
        }
    }

    @Test("Of two spellings that differ in an apostrophe, the more common one is the word")
    func apostropheSpellings() {
        for word in ["want", "don't", "we're", "were", "it's", "its"] { #expect(WordTree.shared.id(word) != nil, "\(word)") }
        for word in ["wan't", "dont", "youre"] { #expect(WordTree.shared.id(word) == nil, "\(word)") }
        #expect(rank("wabt", before: "do you ")?.words.first == "want")
    }

    @Test("The checker decides what is a word, also for a common slip that the list has")
    func listedSlip() {
        func replacement(knows: Set<String>) -> String? {
            TapCorrection.decision(for: "te", before: "turn off te", after: nil, isKnownWord: { knows.contains($0) })?.replacement
        }
        #expect(TypingLexicon.frequency("te") != nil)
        #expect(replacement(knows: ["the"]) == "the")
        #expect(replacement(knows: ["the", "te"]) == nil)
    }

    @Test("A word that the checker knows and no list has needs as much proof as a listed one")
    func knownButUnlisted() {
        let word = "unsubscribes", before = "my inbox is full of " + word
        #expect(TypingLexicon.frequency(word) == nil)
        let result = TapCorrection.ranked(for: word, before: before, after: "",
                                          isKnownWord: { $0 == word || TypingLexicon.frequency($0) != nil })
        #expect(result?.confident != true)
    }

    @Test("I and E in the wrong order are a habit, so the repair also wins where the word is rare")
    func swappedIE() {
        for (typed, meant) in [("recieve", "receive"), ("beleive", "believe"), ("wierd", "weird"), ("freind", "friend")] {
            for before in ["", "I will "] {
                let result = rank(typed, before: before)
                #expect(result?.words.first == meant && result?.confident == true, "\(before)\(typed)")
            }
        }
    }

    @Test("A checker that knows IM as a name does not keep the apostrophe out of I'm")
    func apostropheBeforeName() {
        let knows: (String) -> Bool = { ["Im", "Ive", "Kim"].contains($0) || (TypingLexicon.frequency($0) != nil && !["im", "ive", "kim"].contains($0)) }
        for (typed, meant) in [("Im", "I'm"), ("Ive", "I've")] {
            let result = TapCorrection.ranked(for: typed, before: typed, after: "", automaticInitial: true, isKnownWord: knows)
            #expect(result?.words.first == meant && result?.confident == true, "\(typed)")
        }
        #expect(TapCorrection.ranked(for: "Kim", before: "Kim", after: "", automaticInitial: true, isKnownWord: knows)?.confident != true)
    }
}
