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
            let result = SwipeDecoder.english.candidates(for: path(word), centers: SwipeKeys(centers))
            #expect(result.first?.word == word, "Expected \(word), got \(result.map(\.word))")
        }
    }

    @Test func ranksNearbyThumbTraces() {
        for word in ["hello", "keyboard", "today", "message", "quick", "love"] {
            let result = SwipeDecoder.english.candidates(for: path(word, offset: 0.16), centers: SwipeKeys(centers))
            #expect(result.first?.word == word, "Expected \(word), got \(result.map(\.word))")
        }
    }

    @Test func choosesContractionsAndDoubleLettersFromOnePass() {
        let decoder = SwipeDecoder(words: [("can't", 6), ("better", 6)])
        #expect(decoder.candidates(for: path("cant"), centers: SwipeKeys(centers)).first?.word == "can't")
        #expect(decoder.candidates(for: path("beter"), centers: SwipeKeys(centers)).first?.word == "better")
    }

    @Test func retainsPersonalSpellingWithoutCandidateDuplicates() {
        let decoder = SwipeDecoder(words: [("personalflow", 3)])
        let result = decoder.candidates(for: path("personalflow"), centers: SwipeKeys(centers),
                                        personal: SwipeDecoder(personalWords: ["PersonalFlow", "Ignored phrase", "PersonalFlow"]))
        #expect(result.map(\.word) == ["PersonalFlow"])
    }

    @Test func unevenlySpacedSwipesKeepExactTemplateScores() {
        let decoder = SwipeDecoder(words: [("better", 4), ("keyboard", 4), ("can\'t", 4)])
        for word in ["better", "keyboard", "cant"] {
            let trace = path(word).flatMap { [$0, $0, $0] }
            let results = decoder.candidates(for: trace, centers: SwipeKeys(centers))
            #expect(results.first?.word.replacingOccurrences(of: "'", with: "") == word)
            #expect(abs(results.first?.score ?? 1) < 1e-9)
        }
    }

    @Test func widerSearchRecoversLooseEndpointsAndRoundedWords() {
        let model = SwipeDecoder(words: [("morning", 5)])
        for dx in [-1.7, -1.3, 1.3, 1.7] {
            var loose = path("morning")
            loose[loose.count - 1].x += dx
            #expect(model.candidates(for: loose, centers: SwipeKeys(centers)).first?.word == "morning")
        }
        var offGrid = path("morning")
        offGrid[offGrid.count - 1].x += 10
        #expect(model.candidates(for: offGrid, centers: SwipeKeys(centers)).isEmpty)

        // A start just beyond the narrow endpoint radius must still reach the
        // wider recovery pass rather than returning before it runs.
        var looseStart = path("morning")
        looseStart[0].x += 1.3
        #expect(model.candidates(for: looseStart, centers: SwipeKeys(centers)).first?.word == "morning")

        // Recovery must still reject a path whose start is outside its radius.
        var offGridStart = path("morning")
        offGridStart[0].x += 10
        #expect(model.candidates(for: offGridStart, centers: SwipeKeys(centers)).isEmpty)
    }

    @Test func noisyLetterGridGlidesAlwaysOfferAChoiceAndKeepTheListBounded() {
        let model = SwipeDecoder.english
        for spelling in ["qxobza", "zplkhb", "mnbczp", "azplmokn", "goplkg", "oplqa", "pmlqaz"] {
            let options = model.candidates(for: path(spelling), centers: SwipeKeys(centers))
            #expect((1...8).contains(options.count))
            #expect(SwipeContext.ranked(options, before: "", after: "").count <= 3)
            #expect(options.allSatisfy { $0.score.isFinite })
        }
    }

    @Test func contextCanRescueWordsOutsideTheFirstThreeMatches() {
        for (before, word, start, end) in [("take ", "care", -0.8, 0.8), ("sounds ", "good", -0.8, -0.6),
                                           ("call ", "me", -0.6, -0.6)] {
            var points = path(word)
            points[0].x += start
            points[0].y += 0.3
            points[points.count - 1].x += end
            points[points.count - 1].y -= 0.3
            let context = KeyboardPredictions.nextWords(before: before, capitalized: false, locked: false)
            let matches = SwipeDecoder.english.candidates(for: points, centers: SwipeKeys(centers), context: context)
            let choices = SwipeContext.ranked(matches, before: before, after: "")
            #expect(choices.first?.word == word, "\(before)\(word)")
            #expect(choices.count == 3)
            #expect(SwipeContext.ranked(matches, before: "", after: "") == Array(matches.prefix(3)))
        }
    }

    @Test func rejectsTapAndUnrelatedGeometry() {
        let decoder = SwipeDecoder(words: [("hello", 6), ("help", 6)])
        #expect(decoder.candidates(for: path("hh"), centers: SwipeKeys(centers)).isEmpty)
        #expect(decoder.candidates(for: path("qxobza"), centers: SwipeKeys(centers)).isEmpty)
        #expect(decoder.candidates(for: path("hello"), centers: SwipeKeys([])).isEmpty)
    }

    @Test func everydayPhoneWordsCanBeSwipedOffline() {
        for word in ["swiping", "emoji", "emojis", "keyboards", "dictation", "voicemail"] {
            let candidates = SwipeDecoder.english.candidates(for: path(word), centers: SwipeKeys(centers))
            #expect(candidates.first?.word == word)
        }
    }

    @Test func closeMatchesKeepTheBestWordAndAlternatives() throws {
        for (word, alternative) in [("hello", "help"), ("good", "god"), ("words", "woods")] {
            let offset = path(word).map { CGPoint(x: $0.x + 0.30, y: $0.y + 0.23) }
            let matches = SwipeDecoder.english.candidates(for: offset, centers: SwipeKeys(centers))
            let best = try #require(matches.first)
            #expect(best.word == word)
            #expect(matches.dropFirst().contains { $0.word == alternative })
        }
    }

    @Test func contextCanResolveTheSamePathWithoutForcingAnUnrelatedWord() {
        let model = SwipeDecoder(words: [("were", 5), ("we're", 5), ("hello", 6)])
        let likely = model.candidates(for: path("were"), centers: SwipeKeys(centers), context: ["we're"])
        #expect(likely.first?.word == "we're")
        let unrelated = model.candidates(for: path("hello"), centers: SwipeKeys(centers), context: ["were"])
        #expect(unrelated.first?.word == "hello")
    }

    @Test func theBendInWoodOutweighsTheMoreFrequentWord() {
        let trace: [CGPoint] = [
            .init(x: 1.243, y: 0.193), .init(x: 7.562, y: -0.159), .init(x: 7.768, y: -0.167),
            .init(x: 7.838, y: -0.158), .init(x: 7.772, y: -0.134), .init(x: 7.569, y: -0.095),
            .init(x: 2.258, y: 0.839)
        ]
        let results = SwipeDecoder.english.candidates(for: trace, centers: SwipeKeys(centers))
        #expect(results.first?.word == "wood")
        #expect(results.dropFirst().contains { $0.word == "word" })
    }

    @Test func roundedTurnsDistinguishLeftFromLet() {
        let trace: [CGPoint] = [
            .init(x: 8.63, y: 0.99), .init(x: 2.58, y: 0.16), .init(x: 2.37, y: 0.15),
            .init(x: 2.28, y: 0.17), .init(x: 2.30, y: 0.23), .init(x: 2.45, y: 0.33),
            .init(x: 3.16, y: 0.75), .init(x: 3.35, y: 0.84), .init(x: 3.51, y: 0.87),
            .init(x: 3.63, y: 0.84), .init(x: 3.72, y: 0.75), .init(x: 4.09, y: 0.11)
        ]
        let result = SwipeDecoder.english.candidates(for: trace, centers: SwipeKeys(centers))
        #expect(result.first?.word == "left")
        #expect(result.dropFirst().contains { $0.word == "let" })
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
            let matches = SwipeDecoder.english.candidates(for: thumb, centers: SwipeKeys(centers))
            #expect(matches.contains { $0.word == word })
        }
    }

    /// Synthetic round turns. Subdivide the path twice, clipping each corner.
    @Test func widerTurnsKeepWordsThatWereLostOnLift() {
        for word in ["train", "amazing", "listen", "parking", "travel"] {
            var points = path(word)
            for _ in 0..<2 {
                var rounded = [points[0]]
                for (a, b) in zip(points, points.dropFirst()) {
                    for fraction in [0.25, 0.75] {
                        rounded.append(CGPoint(x: a.x + (b.x - a.x) * fraction,
                                               y: a.y + (b.y - a.y) * fraction))
                    }
                }
                rounded.append(points[points.count - 1])
                points = rounded
            }
            let matches = SwipeDecoder.english.candidates(for: points, centers: SwipeKeys(centers))
            #expect(matches.first?.word == word, "\(word): \(matches.map(\.word))")
        }
    }
}
