import CoreGraphics
import Foundation

/// A touch begins as a tap. Finger movement within the starting key cannot be
/// a swipe, even on the wide outer keys or the taller portrait rows.
struct SwipeStroke {
    let letter: String
    let document: KeyboardDocument
    private let hit: CGRect
    private let pitch: CGSize
    private let allowsGlide: Bool
    private(set) var points: [CGPoint]
    private(set) var startedGliding = false
    var overlapped: Bool

    init(letter: String, document: KeyboardDocument, start: CGPoint, hit: CGRect,
         pitch: CGSize, overlapped: Bool, allowsGlide: Bool) {
        self.letter = letter
        self.document = document
        self.hit = hit
        self.pitch = pitch
        self.allowsGlide = allowsGlide
        self.points = [start]
        self.overlapped = overlapped
    }

    mutating func advance(to point: CGPoint) {
        guard allowsGlide, !overlapped, let last = points.last,
              hypot(last.x - point.x, last.y - point.y) >= 2 else { return }
        if !startedGliding && !hit.contains(point) {
            let start = points[0]
            // Use the same units as the decoder, so a small vertical slip does
            // not turn a tap into a path too short to decode.
            let dx = (point.x - start.x) / pitch.width
            let dy = (point.y - start.y) / pitch.height
            startedGliding = hypot(dx, dy) >= SwipeDecoder.minimumLength
        }
        if points.count == 256 {
            // Keep the whole route, including the first few letters, on long swipes.
            for i in 1..<128 { points[i] = points[i * 2] }
            points.removeLast(128)
            points.append(last)
        }
        points.append(point)
    }

    /// A thumb can drift just beyond the letter rows during lift-off. Stop
    /// at the last letter in that case. A deliberate drag away still cancels.
    func pathForDecoding(in grid: KeyboardGrid, lift: CGPoint) -> [CGPoint]? {
        guard startedGliding else { return nil }
        if grid.letter(at: lift) != nil { return points }
        for i in points.indices.reversed() {
            let p = points[i]
            let drift = hypot((lift.x - p.x) / pitch.width, (lift.y - p.y) / pitch.height)
            guard drift <= 0.85 else { break }
            if grid.letter(at: p) != nil, i > 0 { return Array(points[...i]) }
        }
        return nil
    }

    func acceptsTap(at point: CGPoint) -> Bool {
        !startedGliding && hit.insetBy(dx: -8, dy: -8).contains(point)
    }
}
