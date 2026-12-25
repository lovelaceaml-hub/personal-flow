import CoreGraphics
import Testing
@testable import KeyboardCore

struct TapAlternativesTests {
    private func grid(_ width: CGFloat = 390) -> KeyboardGrid {
        KeyboardGrid(layout: .layout(for: .letters, hasGlobeKey: false),
                     size: CGSize(width: width, height: 260))
    }

    private func tap(_ letter: String, edge: Bool = false, grid: KeyboardGrid) -> TouchEvidence? {
        guard let hit = grid.hitAreas[letter] else { return nil }
        let point = CGPoint(x: edge ? hit.maxX - grid.pitch.width * 0.01 : hit.midX, y: hit.midY)
        return TouchEvidence(letter: letter, point: point, grid: grid)
    }

    @Test func aTapNearTheNextKeySupportsIt() throws {
        let keys = grid()
        func trace(edge: Bool) throws -> [TouchEvidence] {
            try ["h", "i", "m", "e"].map { try #require(tap($0, edge: edge && $0 == "i", grid: keys)) }
        }
        func weighed(_ trace: [TouchEvidence], personal: Set<String> = []) -> TapCorrection.Weighed? {
            TapCorrection.weighed("hime", before: "go hime", after: "", personalWords: personal, automaticInitial: false,
                                  evidence: trace, isKnownWord: { ["home", "hike"].contains($0) })
        }
        let middle = try #require(weighed([])), edge = try #require(weighed(trace(edge: true)))
        #expect(middle.readings.first == "home" && edge.readings.first == "home")
        #expect(edge.lead > middle.lead + 2)
        // Without a point for every letter, none counts.
        let partial = try weighed(Array(trace(edge: true).dropLast()))
        #expect(partial?.lead == middle.lead)
        #expect(try weighed(trace(edge: true), personal: ["hime"]) == nil)
    }
}
