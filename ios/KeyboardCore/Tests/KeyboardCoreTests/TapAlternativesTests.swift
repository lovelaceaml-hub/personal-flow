import CoreGraphics
import Testing
@testable import KeyboardCore

struct TapAlternativesTests {
    private func grid(_ width: CGFloat = 390) -> KeyboardGrid {
        KeyboardGrid(layout: .layout(for: .letters, hasGlobeKey: false),
                     size: CGSize(width: width, height: 260))
    }

    private func tap(_ letter: String, edge: Bool = false, grid: KeyboardGrid,
                     layout: TapCalibration.Layout = .portrait) -> TapCalibration.Evidence? {
        guard let hit = grid.hitAreas[letter] else { return nil }
        let point = CGPoint(x: edge ? hit.maxX - grid.pitch.width * 0.01 : hit.midX, y: hit.midY)
        return TapCalibration.touchEvidence(letter: letter, point: point, grid: grid, layout: layout)
    }

    @Test func boundarySupportsNeighborAcrossSizes() throws {
        for width: CGFloat in [320, 390, 800] {
            let keys = grid(width)
            let edge = try #require(tap("f", edge: true, grid: keys))
            let center = try #require(tap("a", grid: keys))
            let scores = TapCalibration.alternatives(for: "fa", evidence: [edge, center])
            let score = try #require(scores["ga"])
            #expect(score > 0 && score <= 0.6)
            #expect(scores.count == 1)
        }
    }

    @Test func twoUncertainTapsProduceBoundedCombinations() throws {
        let keys = grid()
        let edge = try #require(tap("f", edge: true, grid: keys))
        let scores = TapCalibration.alternatives(for: "ff", evidence: [edge, edge])
        #expect(scores["gf"] != nil && scores["fg"] != nil)
        let combined = try #require(scores["gg"])
        #expect(combined > 0 && combined <= 1.2)
        #expect(TapCalibration.alternatives(for: "fff", evidence: [edge, edge, edge]).isEmpty)
    }

    @Test func incompleteMixedAndInvalidEvidenceIsDiscarded() throws {
        let keys = grid()
        let edge = try #require(tap("f", edge: true, grid: keys))
        let otherLayout = try #require(tap("a", grid: keys, layout: .landscape))
        let invalid = TapCalibration.Evidence(layout: .portrait, letter: "a", x: .nan, y: 0)
        let outlier = TapCalibration.Evidence(layout: .portrait, letter: "a", x: 2, y: 0)
        #expect(TapCalibration.alternatives(for: "fa", evidence: [edge]).isEmpty)
        #expect(TapCalibration.alternatives(for: "af", evidence: [edge, otherLayout]).isEmpty)
        #expect(TapCalibration.alternatives(for: "fa", evidence: [edge, otherLayout]).isEmpty)
        #expect(TapCalibration.alternatives(for: "fa", evidence: [edge, invalid]).isEmpty)
        #expect(TapCalibration.alternatives(for: "fa", evidence: [edge, outlier]).isEmpty)
        #expect(TapCalibration.touchEvidence(letter: "f", point: .zero, grid: keys) == nil)
    }
}

extension TapAlternativesTests {
    @Test func spatialSupportChangesRankingOnlyForAnAlignedWord() throws {
        let keys = grid()
        let letters = ["h", "i", "m", "e"]
        let samples = try letters.map { letter in
            try #require(tap(letter, edge: letter == "i", grid: keys))
        }
        func ranking(_ trace: [TapCalibration.Evidence], protected: Set<String> = [],
                     level: CorrectionLevel = .balanced) -> TapCorrection.Ranking? {
            TapCorrection.ranked(for: "hime", before: "go hime", after: "", personalWords: protected,
                                 level: level, evidence: trace, isKnownWord: { ["home", "hike"].contains($0) })
        }
        #expect(ranking([])?.confident == false)
        #expect(ranking(samples)?.words.first == "home")
        #expect(ranking(samples)?.confident == true)
        #expect(ranking(samples, level: .conservative)?.confident == false)
        #expect(ranking(samples, protected: ["hime"]) == nil)
        #expect(ranking(Array(samples.dropLast()))?.confident == false)
    }
}
