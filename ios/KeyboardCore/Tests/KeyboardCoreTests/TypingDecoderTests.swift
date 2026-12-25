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
        for word in ["home", "days", "were", "form", "he", "or", "suitcase", "kids"] {
            #expect(best(word) == word, "\(word)")
        }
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
            let evidence = taps.map { TapCalibration.Evidence(layout: .portrait, letter: $0.0, x: $0.1, y: 0) }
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
}
