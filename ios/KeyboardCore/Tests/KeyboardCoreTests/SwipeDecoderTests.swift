import Foundation
import Testing
@testable import KeyboardCore

struct SwipeDecoderTests {
    private var centers: [CGPoint] {
        let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
        let insets = [0.0, 0.5, 1.5]
        return "abcdefghijklmnopqrstuvwxyz".map { letter in
            for (row, letters) in rows.enumerated() {
                if let index = letters.firstIndex(of: letter) {
                    let column = letters.distance(from: letters.startIndex, to: index)
                    return CGPoint(x: Double(column) + insets[row], y: Double(row))
                }
            }
            preconditionFailure("Missing center")
        }
    }

    private func path(_ word: String, offset: Double = 0) -> [CGPoint] {
        word.utf8.enumerated().map { index, letter in
            let center = centers[Int(letter - 97)]
            let direction = index.isMultiple(of: 2) ? 1.0 : -1.0
            return CGPoint(x: center.x + offset * direction, y: center.y - offset * direction)
        }
    }

    @Test func ranksCommonWordsFromBundledLexicon() {
        for word in ["hello", "swift", "keyboard", "today", "message", "quick", "love", "thank"] {
            let result = SwipeDecoder.english.candidates(for: path(word), centers: centers)
            #expect(result.first?.word == word, "Expected \(word), got \(result.map(\.word))")
            #expect(SwipeDecoder.shouldInsert(result))
        }
    }

    @Test func ranksNearbyThumbTraces() {
        for word in ["hello", "keyboard", "today", "message", "quick", "love"] {
            let result = SwipeDecoder.english.candidates(for: path(word, offset: 0.16), centers: centers)
            #expect(result.first?.word == word, "Expected \(word), got \(result.map(\.word))")
        }
    }

    @Test func choosesContractionsAndDoubleLettersFromOnePass() {
        let decoder = SwipeDecoder(words: [("can't", 6), ("better", 6)])
        #expect(decoder.candidates(for: path("cant"), centers: centers).first?.word == "can't")
        #expect(decoder.candidates(for: path("beter"), centers: centers).first?.word == "better")
    }

    @Test func retainsPersonalSpellingWithoutCandidateDuplicates() {
        let decoder = SwipeDecoder(words: [("personalflow", 3)])
        let result = decoder.candidates(for: path("personalflow"), centers: centers,
                                        personal: SwipeDecoder(personalWords: ["PersonalFlow", "Ignored phrase", "PersonalFlow"]))
        #expect(result.map(\.word) == ["PersonalFlow"])
    }

    @Test func unevenlySpacedSwipesKeepExactTemplateScores() {
        let decoder = SwipeDecoder(words: [("better", 4), ("keyboard", 4), ("can\'t", 4)])
        for word in ["better", "keyboard", "cant"] {
            let trace = path(word).flatMap { [$0, $0, $0] }
            let results = decoder.candidates(for: trace, centers: centers)
            #expect(results.first?.word.replacingOccurrences(of: "'", with: "") == word)
            #expect(abs(results.first?.score ?? 1) < 1e-9)
        }
    }

    @Test func rejectsTapAndUnrelatedGeometry() {
        let decoder = SwipeDecoder(words: [("hello", 6), ("help", 6)])
        #expect(decoder.candidates(for: path("hh"), centers: centers).isEmpty)
        #expect(decoder.candidates(for: path("qxobza"), centers: centers).isEmpty)
        #expect(decoder.candidates(for: path("hello"), centers: []).isEmpty)
    }

    @Test func everydayPhoneWordsCanBeSwipedOffline() {
        for word in ["swiping", "emoji", "emojis", "keyboards", "dictation", "voicemail"] {
            let candidates = SwipeDecoder.english.candidates(for: path(word), centers: centers)
            #expect(candidates.first?.word == word)
            #expect(SwipeDecoder.shouldInsert(candidates))
        }
    }

    @Test func aCloseRunnerUpNeedsConfirmationForAnImperfectSwipe() {
        let pair = [SwipeDecoder.Candidate(word: "were", score: 0.37),
                    SwipeDecoder.Candidate(word: "we're", score: 0.44)]
        #expect(!SwipeDecoder.shouldInsert(pair))
        #expect(SwipeDecoder.shouldInsert([SwipeDecoder.Candidate(word: "were", score: 0.71)]))
    }

    @Test func ambiguousNoisyTraceWaitsForSelection() {
        let candidates = [SwipeDecoder.Candidate(word: "car", score: 0.53),
                          SwipeDecoder.Candidate(word: "carry", score: 0.55)]
        #expect(!SwipeDecoder.shouldInsert(candidates))
        #expect(!SwipeDecoder.shouldInsert([]))
    }

    @Test func contextCanResolveTheSamePathWithoutForcingAnUnrelatedWord() {
        let model = SwipeDecoder(words: [("were", 5), ("we're", 5), ("hello", 6)])
        let likely = model.candidates(for: path("were"), centers: centers, context: ["we're"])
        #expect(likely.first?.word == "we're")
        let unrelated = model.candidates(for: path("hello"), centers: centers, context: ["were"])
        #expect(unrelated.first?.word == "hello")
    }

    @Test func curvedSwipesWithThumbOffsetsStillOfferTheRightWord() {
        for word in ["hello", "love", "message", "keyboard", "thanks", "please", "tomorrow"] {
            let points = path(word, offset: 0.25)
            var thumb = [points[0]]
            for i in 1..<(points.count - 1) {
                let middle = points[i]
                for neighbor in [points[i - 1], points[i + 1]] {
                    thumb.append(CGPoint(x: middle.x * 0.88 + neighbor.x * 0.12,
                                         y: middle.y * 0.88 + neighbor.y * 0.12))
                }
            }
            thumb.append(points[points.count - 1])
            let matches = SwipeDecoder.english.candidates(for: thumb, centers: centers)
            #expect(matches.contains { $0.word == word })
        }
    }
}
