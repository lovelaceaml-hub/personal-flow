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

    @Test("Tap-only typing keeps a letter when the thumb drifts just outside its key")
    func tapOnlyThumbDrift() throws {
        for width: CGFloat in [300, 320, 390, 440, 852] {
            let grid = grid(width)
            let hit = try #require(grid.hitAreas["g"])
            let start = CGPoint(x: hit.minX + 1, y: hit.midY)
            let lift = CGPoint(x: hit.maxX + 3, y: hit.midY)
            var touch = SwipeStroke(letter: "g", document: document, start: start,
                                    hit: hit, pitch: grid.pitch, overlapped: false, allowsGlide: false)
            touch.advance(to: lift)
            #expect(touch.acceptsTap(at: lift))
            #expect(touch.points == [start])
            #expect(!touch.acceptsTap(at: CGPoint(x: hit.maxX + 12, y: hit.midY)))
        }
    }

    @Test("A lift within tap tolerance keeps the letter even when swipe is enabled")
    func swipeEnabledThumbDrift() throws {
        for width: CGFloat in [300, 320, 390, 440, 852] {
            let grid = grid(width)
            let hit = try #require(grid.hitAreas["g"])
            let start = CGPoint(x: hit.minX + 1, y: hit.midY)
            let lift = CGPoint(x: hit.maxX + 3, y: hit.midY)
            var touch = SwipeStroke(letter: "g", document: document, start: start,
                                    hit: hit, pitch: grid.pitch, overlapped: false, allowsGlide: true)
            touch.advance(to: lift)
            #expect(touch.acceptsTap(at: lift))
            #expect(!touch.startedGliding)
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
}
