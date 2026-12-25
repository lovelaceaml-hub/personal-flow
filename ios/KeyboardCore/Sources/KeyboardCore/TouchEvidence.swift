import CoreGraphics
import Foundation

/// Where a tap landed, measured from the middle of its key in key pitches.
/// It lives with the word being typed and is never saved.
struct TouchEvidence: Equatable, Sendable {
    let letter: String
    let x: Double
    let y: Double

    init(letter: String, x: Double, y: Double) {
        self.letter = letter
        self.x = x
        self.y = y
    }

    init?(letter: String, point: CGPoint, grid: KeyboardGrid) {
        guard letter.utf8.count == 1, letter.first?.isLetter == true, let cell = grid.cell(for: letter, near: point),
              cell.hit.contains(point), grid.letter(at: point) != nil,
              grid.pitch.width.isFinite, grid.pitch.height.isFinite,
              grid.pitch.width > 0, grid.pitch.height > 0 else { return nil }
        let x = Double((point.x - cell.face.midX) / grid.pitch.width)
        let y = Double((point.y - cell.face.midY) / grid.pitch.height)
        // The outer keys also take touches in the room beside them.
        guard x.isFinite, y.isFinite, hypot(x, y) <= 1.2 else { return nil }
        self.init(letter: letter, x: x, y: y)
    }
}
