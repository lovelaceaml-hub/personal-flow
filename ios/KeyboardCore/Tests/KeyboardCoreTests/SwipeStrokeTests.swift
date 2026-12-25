import CoreGraphics
import Foundation
import Testing
@testable import KeyboardCore

@Suite("Letter taps and swipes")
struct SwipeStrokeTests {
    private let document = KeyboardDocument(id: UUID(), revision: 0, before: nil, after: nil, hasSelection: false)

    private func grid(_ width: CGFloat) -> KeyboardGrid {
        let layout = KeyboardLayout.layout(for: .letters, hasGlobeKey: false)
        let height = KeyboardGrid.preferredHeight(width: width) - 47
        return KeyboardGrid(layout: layout, size: CGSize(width: width, height: height))
    }

    private func stroke(_ letter: String, in grid: KeyboardGrid, allowsGlide: Bool = true) throws -> SwipeStroke {
        let face = try #require(grid.letters[letter])
        let hit = try #require(grid.hitAreas[letter])
        return SwipeStroke(letter: letter, document: document,
                           start: CGPoint(x: face.midX, y: face.midY),
                           hit: hit, pitch: grid.pitch, overlapped: false, allowsGlide: allowsGlide)
    }

    private func stroke(_ letter: String, in grid: KeyboardGrid, from start: CGPoint,
                        allowsGlide: Bool = true) throws -> SwipeStroke {
        SwipeStroke(letter: letter, document: document, start: start, hit: try #require(grid.hitAreas[letter]),
                    pitch: grid.pitch, overlapped: false, allowsGlide: allowsGlide)
    }

    @Test("A 22 point slip inside G stays a tap")
    func thumbSlip() throws {
        let grid = grid(440)
        var touch = try stroke("g", in: grid)
        let start = try #require(touch.points.first)
        let end = CGPoint(x: start.x, y: start.y + 22)
        touch.advance(to: end)
        #expect(touch.acceptsTap(at: end))
        #expect(!touch.startedGliding)
    }

    @Test("Sliding to any inside corner of the same letter does not lose it")
    func outerKeys() throws {
        for width: CGFloat in [300, 312, 320, 390, 440, 852] {
            let grid = grid(width)
            for (letter, hit) in grid.hitAreas {
                for x in [hit.minX + 0.1, hit.maxX - 0.1] {
                    for y in [hit.minY + 0.1, hit.maxY - 0.1] {
                        var touch = try stroke(letter, in: grid)
                        let end = CGPoint(x: x, y: y)
                        touch.advance(to: end)
                        #expect(touch.acceptsTap(at: end))
                    }
                }
            }
        }
    }

    @Test("Adjacent letters and a return to the first key stay a swipe")
    func shortSwipe() throws {
        for width: CGFloat in [300, 312, 320, 390, 440, 852] {
            let grid = grid(width)
            var touch = try stroke("i", in: grid)
            let next = try #require(grid.letters["o"])
            let start = try #require(touch.points.first)
            touch.advance(to: CGPoint(x: next.midX, y: next.midY))
            #expect(touch.startedGliding)
            touch.advance(to: start)
            #expect(!touch.acceptsTap(at: start))
        }
    }

    @Test("A drift just past the key stays a tap, with swipe typing on or off")
    func thumbDrift() throws {
        for width: CGFloat in [300, 320, 390, 440, 852] {
            for allowsGlide in [true, false] {
                let grid = grid(width)
                let hit = try #require(grid.hitAreas["g"])
                let start = CGPoint(x: hit.minX + 1, y: hit.midY)
                let lift = CGPoint(x: hit.maxX + 3, y: hit.midY)
                var touch = try stroke("g", in: grid, from: start, allowsGlide: allowsGlide)
                touch.advance(to: lift)
                #expect(touch.acceptsTap(at: lift))
                #expect(!touch.startedGliding)
                if !allowsGlide {
                    #expect(touch.points == [start])
                    #expect(!touch.acceptsTap(at: CGPoint(x: hit.maxX + 12, y: hit.midY)))
                }
            }
        }
    }

    @Test("Every slip from every edge of every key is either the letter or a swipe")
    func noDeadBand() throws {
        for width: CGFloat in [300, 320, 390, 440, 852] {
            let grid = grid(width)
            for (letter, hit) in grid.hitAreas {
                for start in [CGPoint(x: hit.minX + 4, y: hit.midY), CGPoint(x: hit.maxX - 4, y: hit.midY),
                              CGPoint(x: hit.midX, y: hit.minY + 6), CGPoint(x: hit.midX, y: hit.maxY - 6)] {
                    for direction in [CGVector(dx: 1, dy: 0), CGVector(dx: -1, dy: 0),
                                      CGVector(dx: 0, dy: 1), CGVector(dx: 0, dy: -1)] {
                        var touch = try stroke(letter, in: grid, from: start)
                        for slip in stride(from: CGFloat(1), through: 60, by: 1) {
                            let point = CGPoint(x: start.x + direction.dx * slip, y: start.y + direction.dy * slip)
                            touch.advance(to: point)
                            #expect(touch.acceptsTap(at: point) != touch.startedGliding)
                        }
                        #expect(touch.points.count > 1)
                    }
                }
            }
        }
    }

    @Test("Overlapping thumbs cannot start a swipe or type a far-away key")
    func overlapping() throws {
        var touch = try stroke("a", in: grid(440))
        touch.overlapped = true
        let far = CGPoint(x: 375, y: 120)
        touch.advance(to: far)
        #expect(!touch.startedGliding)
        #expect(!touch.acceptsTap(at: far))
        let start = try #require(touch.points.first)
        #expect(touch.acceptsTap(at: start))
    }

    @Test("A small slip below M keeps the final letter, a drag off the keyboard cancels")
    func bottomRowLift() throws {
        let grid = grid(440)
        var touch = try stroke("a", in: grid)
        let m = try #require(grid.letters["m"])
        let end = CGPoint(x: m.midX, y: m.midY)
        touch.advance(to: end)
        let slip = CGPoint(x: end.x, y: end.y + grid.pitch.height * 0.72)
        touch.advance(to: slip)
        #expect(touch.pathForDecoding(in: grid, lift: slip)?.last == end)
        let cancelled = CGPoint(x: end.x, y: end.y + grid.pitch.height * 1.6)
        touch.advance(to: cancelled)
        #expect(touch.pathForDecoding(in: grid, lift: cancelled) == nil)
    }

    @Test("Long strokes keep early bends and both ends in bounded storage")
    func longPath() throws {
        var touch = try stroke("q", in: grid(440))
        let start = try #require(touch.points.first)
        for i in 1...500 {
            let x = i < 125 ? start.x + CGFloat(i * 3) : 395
            touch.advance(to: CGPoint(x: x, y: start.y + (i.isMultiple(of: 2) ? 6 : 0)))
        }
        #expect(touch.points.count <= 256)
        #expect(touch.points.first == start)
        #expect(touch.points.last == CGPoint(x: 395, y: start.y + 6))
        #expect(touch.points.contains { $0.x > 100 && $0.x < 200 })
    }

    // MARK: Order of fingers

    private func begin(_ letter: String, _ id: Int, in grid: KeyboardGrid,
                       _ touches: inout TouchSequence<Int>) throws -> String {
        guard !touches.isGliding else { return "" }
        let typed = touches.takePendingForNewTouch().map(\.letter).joined()
        var new = try stroke(letter, in: grid)
        new.overlapped = !touches.isEmpty
        touches.begin(id, new)
        return typed
    }

    private func lift(_ id: Int, _ touches: inout TouchSequence<Int>) throws -> String {
        let at = try #require(touches[id]).location
        guard let stroke = touches.end(id, at: at), stroke.acceptsTap(at: at) else { return "" }
        return stroke.letter
    }

    @Test("Rolling thumbs type in the order the fingers landed, each letter once")
    func rollover() throws {
        let grid = grid(390)
        var touches = TouchSequence<Int>()
        var typed = try begin("a", 1, in: grid, &touches)
        typed += try begin("b", 2, in: grid, &touches)
        #expect(typed == "a")
        #expect(Set(touches.held.map(\.letter)) == ["a", "b"])
        typed += try lift(2, &touches)
        typed += try lift(1, &touches)
        #expect(typed == "ab")
        #expect(touches.isEmpty)
        for (letter, id) in [("w", 3), ("o", 4), ("r", 5), ("d", 6)] { typed += try begin(letter, id, in: grid, &touches) }
        for id in [6, 3, 5, 4] { typed += try lift(id, &touches) }
        #expect(typed == "abword")
    }

    @Test("Another key takes a held letter first, and its lift adds nothing")
    func flushBeforeAnotherKey() throws {
        let grid = grid(390)
        var touches = TouchSequence<Int>()
        _ = try begin("d", 1, in: grid, &touches)
        #expect(touches.isWaiting)
        #expect(touches.takePending().map(\.letter) == ["d"])
        #expect(!touches.isWaiting)
        #expect(touches.takePending().isEmpty)
        #expect(try lift(1, &touches).isEmpty)

        _ = try begin("e", 2, in: grid, &touches)
        touches.cancel(2)
        #expect(touches.takePending().isEmpty)
    }

    @Test("A swipe in progress is neither typed as a letter nor broken by a resting finger")
    func swipeIsNotFlushed() throws {
        let grid = grid(390)
        var touches = TouchSequence<Int>()
        _ = try begin("h", 1, in: grid, &touches)
        let end = try #require(grid.letters["o"])
        touches.move(1, to: CGPoint(x: end.midX, y: end.midY))
        #expect(touches.isGliding)
        #expect(touches.takePending().isEmpty)
        #expect(touches.isWaiting)
        #expect(touches.held.isEmpty)
        #expect(try begin("a", 2, in: grid, &touches).isEmpty)
        #expect(touches[2] == nil)
        #expect(touches.end(1, at: CGPoint(x: end.midX, y: end.midY))?.startedGliding == true)
    }

    @Test("A finger dragged away with swiping off is not typed by the next key")
    func draggedAway() throws {
        let grid = grid(390)
        var touches = TouchSequence<Int>()
        touches.begin(1, try stroke("a", in: grid, allowsGlide: false))
        touches.move(1, to: CGPoint(x: 300, y: 20))
        #expect(touches.takePending().isEmpty)
        #expect(touches.end(1, at: CGPoint(x: 300, y: 20))?.acceptsTap(at: CGPoint(x: 300, y: 20)) == false)
    }
}
