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
