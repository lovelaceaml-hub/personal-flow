import CoreGraphics
import Testing
@testable import KeyboardCore

struct TouchEvidenceTests {
    @Test func measuresFromTheMiddleOfTheKey() throws {
        let grid = KeyboardGrid(layout: .layout(for: .letters, hasGlobeKey: false), size: CGSize(width: 390, height: 260))
        let face = try #require(grid.letters["g"]), middle = CGPoint(x: face.midX, y: face.midY)
        #expect(TouchEvidence(letter: "g", point: middle, grid: grid) == .init(letter: "g", x: 0, y: 0))
        let beside = CGPoint(x: middle.x + grid.pitch.width * 0.25, y: middle.y)
        #expect(abs((TouchEvidence(letter: "g", point: beside, grid: grid)?.x ?? 0) - 0.25) < 0.001)
        // Not on that key, not on any key, or not a letter.
        #expect(TouchEvidence(letter: "f", point: middle, grid: grid) == nil)
        #expect(TouchEvidence(letter: "g", point: .zero, grid: grid) == nil)
        #expect(TouchEvidence(letter: "1", point: middle, grid: grid) == nil)
    }
}
