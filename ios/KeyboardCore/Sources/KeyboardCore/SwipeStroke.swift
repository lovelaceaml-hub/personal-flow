import CoreGraphics
import Foundation

/// A touch begins as a tap. It becomes a swipe only once it has left the starting key,
/// with its tap tolerance, and travelled as far as the shortest path the decoder reads.
/// Everything short of that is still the letter, so a small slip never types nothing.
struct SwipeStroke {
    let letter: String
    let document: KeyboardDocument
    private let tapArea: CGRect
    private let pitch: CGSize
    private let allowsGlide: Bool
    private(set) var points: [CGPoint]
    private(set) var location: CGPoint
    private(set) var startedGliding = false
    var overlapped: Bool

    init(letter: String, document: KeyboardDocument, start: CGPoint, hit: CGRect,
         pitch: CGSize, overlapped: Bool, allowsGlide: Bool) {
        self.letter = letter
        self.document = document
        self.tapArea = hit.insetBy(dx: -8, dy: -8)
        self.pitch = pitch
        self.allowsGlide = allowsGlide
        self.location = start
        self.points = [start]
        self.overlapped = overlapped
    }

    mutating func advance(to point: CGPoint) {
        location = point
        guard allowsGlide, !overlapped, let last = points.last else { return }
        let begins = !startedGliding && !tapArea.contains(point) && travel(to: point) >= SwipeDecoder.minimumLength
        if begins { startedGliding = true }
        // The sample that starts the swipe is always kept, so its path is never too short to decode.
        guard begins || hypot(last.x - point.x, last.y - point.y) >= 2 else { return }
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
        !startedGliding && (tapArea.contains(point) || travel(to: point) < SwipeDecoder.minimumLength)
    }

    /// Distance from the touch-down in key pitches, the unit the decoder uses.
    private func travel(to point: CGPoint) -> CGFloat {
        hypot((point.x - points[0].x) / pitch.width, (point.y - points[0].y) / pitch.height)
    }
}

/// The fingers on the letter keys, in the order they landed. Fast two-thumb typing lifts
/// fingers out of order, so a letter commits when the next key goes down, not only at its lift.
struct TouchSequence<ID: Hashable> {
    private var touches: [(id: ID, stroke: SwipeStroke, committed: Bool)] = []

    /// A finger drawing a word owns the keyboard. Another finger resting on it types nothing.
    var isGliding: Bool { touches.contains { $0.stroke.startedGliding } }
    var isEmpty: Bool { touches.isEmpty }
    /// A finger is down whose letter or swipe is not typed yet.
    var isWaiting: Bool { touches.contains { !$0.committed } }
    /// Letters under a finger, including ones already typed, for the pressed highlight.
    var held: [SwipeStroke] { touches.filter { !$0.stroke.startedGliding }.map(\.stroke) }

    subscript(id: ID) -> SwipeStroke? { touches.first { $0.id == id }?.stroke }

    /// Take every waiting letter, oldest first. Call this when any other key goes down.
    mutating func takePending() -> [SwipeStroke] {
        var letters: [SwipeStroke] = []
        for i in touches.indices where !touches[i].committed && touches[i].stroke.acceptsTap(at: touches[i].stroke.location) {
            touches[i].committed = true
            letters.append(touches[i].stroke)
        }
        return letters
    }

    /// Another finger is landing. Type what is held, and stop either finger from drawing.
    mutating func takePendingForNewTouch() -> [SwipeStroke] {
        for i in touches.indices { touches[i].stroke.overlapped = true }
        return takePending()
    }

    mutating func begin(_ id: ID, _ stroke: SwipeStroke) {
        touches.append((id, stroke, false))
    }

    mutating func move(_ id: ID, to point: CGPoint) {
        guard let i = touches.firstIndex(where: { $0.id == id }), !touches[i].committed else { return }
        touches[i].stroke.advance(to: point)
    }

    /// Returns the stroke to finish, or nil when its letter is already typed.
    mutating func end(_ id: ID, at point: CGPoint) -> SwipeStroke? {
        move(id, to: point)
        guard let i = touches.firstIndex(where: { $0.id == id }) else { return nil }
        let touch = touches.remove(at: i)
        return touch.committed ? nil : touch.stroke
    }

    /// Returns the stroke the system took away. It types nothing.
    @discardableResult
    mutating func cancel(_ id: ID) -> SwipeStroke? {
        guard let i = touches.firstIndex(where: { $0.id == id }) else { return nil }
        return touches.remove(at: i).stroke
    }

    mutating func removeAll() { touches.removeAll() }
}
