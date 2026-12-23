import CoreGraphics
import Foundation
import Testing
@testable import KeyboardCore

@Suite("Split keyboard geometry")
struct KeyboardSplitTests {
    private static let splits: [KeyboardSplit] = [
        KeyboardSplit(), KeyboardSplit(repeatsMiddleLetters: true), KeyboardSplit(reach: 440)
    ]
    /// The inner screen upright and on its side, with and without room taken at the sides.
    private static let widths: [CGFloat] = [626, 669, 860, 890, 951]

    private func grid(_ split: KeyboardSplit, width: CGFloat = 951, plane: KeyboardPlane = .letters,
                      globe: Bool = false) -> KeyboardGrid {
        let height = KeyboardGrid.preferredHeight(width: width, arrangement: .split(split)) - 47
        return KeyboardGrid(layout: .layout(for: plane, hasGlobeKey: globe),
                            size: CGSize(width: width, height: height), arrangement: .split(split))
    }

    private func center(_ letter: Character, in grid: KeyboardGrid) throws -> CGPoint {
        let face = try #require(grid.letters[String(letter)])
        return CGPoint(x: face.midX, y: face.midY)
    }

    @Test("Keys stay inside the keyboard, clear of the hinge and big enough for a thumb")
    func placement() {
        for split in Self.splits {
            for width in Self.widths {
                for plane in KeyboardPlane.allCases {
                    for globe in [false, true] {
                        let grid = grid(split, width: width, plane: plane, globe: globe)
                        let hinge = width / 2
                        for row in grid.rows {
                            var x: CGFloat = 0
                            for cell in row {
                                #expect(cell.hit.minX >= x - 0.001 && cell.hit.maxX <= width + 0.001)
                                #expect(cell.hit.insetBy(dx: -0.001, dy: -0.001).contains(cell.face))
                                // Letters may be narrower than controls, as they are on the ordinary keyboard.
                                var least: CGFloat = 44
                                if case .character = cell.key { least = 42 }
                                #expect(cell.hit.width >= least && cell.hit.height >= 44)
                                let clearance = min(abs(cell.face.minX - hinge), abs(cell.face.maxX - hinge))
                                #expect(clearance >= KeyboardSplit.hingeClearance - 0.001)
                                #expect((cell.face.minX < hinge) == (cell.face.maxX < hinge))
                                x = cell.hit.maxX
                            }
                            #expect(row.first?.hit.minX == 0)
                            #expect(abs((row.last?.hit.maxX ?? 0) - width) < 0.001)
                        }
                    }
                }
            }
        }
    }

    @Test("Nothing is missing, and every control keeps its order")
    func sameKeys() {
        for split in Self.splits {
            for plane in KeyboardPlane.allCases {
                let layout = KeyboardLayout.layout(for: plane, hasGlobeKey: true)
                let grid = grid(split, plane: plane, globe: true)
                for (i, row) in grid.rows.enumerated() {
                    var keys = row.filter { !$0.isRepeat }.map(\.key)
                    if i == 3 {
                        #expect(keys.filter { $0 == .space }.count == 2)
                        keys.remove(at: keys.lastIndex(of: .space)!)
                    }
                    #expect(keys == layout.rows[i])
                }
            }
            #expect(grid(split).letters.count == 26)
            #expect(grid(split).letterCells.count == (split.repeatsMiddleLetters ? 32 : 26))
        }
    }

    @Test("A touch in the gap types the key beside it or nothing")
    func gapTouches() {
        for split in Self.splits {
            for width in Self.widths {
                let grid = grid(split, width: width)
                #expect((0..<4).allSatisfy { grid.letter(at: CGPoint(x: width / 2, y: 20 + CGFloat($0) * 58)) == nil })
                for x in stride(from: CGFloat(0), to: width, by: 3) {
                    for row in 0..<3 {
                        let point = CGPoint(x: x, y: (CGFloat(row) + 0.5) * grid.pitch.height)
                        guard let letter = grid.letter(at: point) else { continue }
                        let nearest = grid.rows[row].min { abs($0.face.midX - x) < abs($1.face.midX - x) }
                        // The wide Shift and Delete keys make the midpoint of a gap differ from the nearest center.
                        if nearest?.letter != nil { #expect(nearest?.letter == letter) }
                    }
                }
            }
        }
    }

    @Test("Swiped words keep their ordinary shape across the gap")
    func swipesAcrossTheGap() throws {
        let words = ["hello", "world", "good", "morning", "the", "keyboard", "thing", "bring", "very", "about",
                     "people", "notebook", "right", "every", "water", "house"]
        let full = KeyboardGrid(layout: .layout(for: .letters, hasGlobeKey: false), size: CGSize(width: 390, height: 215))
        for split in Self.splits {
            for width in [669, 951] as [CGFloat] {
                let grid = grid(split, width: width)
                for word in words {
                    let expected = SwipeDecoder.english.candidates(
                        for: full.swipePath(try word.map { try center($0, in: full) }), centers: full.swipeCenters).first?.word
                    let result = SwipeDecoder.english.candidates(
                        for: grid.swipePath(try word.map { try center($0, in: grid) }), centers: grid.swipeCenters).first?.word
                    #expect(result == expected, "\(word) at \(width)")
                }
            }
        }
    }

    @Test("Closing the gap restores the ordinary spacing between letters")
    func closedCenters() {
        let full = KeyboardGrid(layout: .layout(for: .letters, hasGlobeKey: false), size: CGSize(width: 390, height: 215))
        let ordinary = full.swipeCenters
        for split in Self.splits {
            let centers = grid(split).swipeCenters
            #expect(centers.count == 26)
            for i in centers.indices {
                #expect(abs((centers[i].x - centers[0].x) - (ordinary[i].x - ordinary[0].x)) < 0.001)
                #expect(abs(centers[i].y - ordinary[i].y) < 0.001)
            }
        }
    }

    @Test("A repeated letter reads as itself on its own half")
    func repeatedLetters() throws {
        let grid = grid(KeyboardSplit(repeatsMiddleLetters: true))
        let repeats = grid.letterCells.filter(\.isRepeat)
        #expect(Set(repeats.compactMap(\.letter)) == ["t", "g", "v", "y", "h", "b"])
        let centers = grid.swipeCenters
        for cell in repeats {
            let letter = try #require(cell.letter)
            let point = CGPoint(x: cell.face.midX, y: cell.face.midY)
            #expect(grid.letter(at: point) == letter)
            #expect(grid.cell(for: letter, near: point)?.isRepeat == true)
            #expect(TapCalibration().letter(at: point, in: grid) == letter)
            let evidence = try #require(TapCalibration.touchEvidence(letter: letter, point: point, grid: grid))
            #expect(abs(evidence.x) < 0.001 && evidence.layout == .split)
            let index = Int(letter.utf8.first!) - 97
            let mapped = grid.swipePath([point])[0]
            #expect(abs(mapped.x - centers[index].x) < 0.001)
        }
    }

    @Test("Calibration from one arrangement never moves a key on the other")
    func separateCalibration() throws {
        let split = grid(KeyboardSplit())
        let full = KeyboardGrid(layout: .layout(for: .letters, hasGlobeKey: false), size: CGSize(width: 390, height: 215))
        var profile = TapCalibration()
        for _ in 0..<16 { _ = profile.observe(.init(layout: .split, letter: "g", x: -0.2, y: 0), intended: "g") }
        let f = try #require(full.hitAreas["f"]), splitF = try #require(split.hitAreas["f"])
        let edge = CGPoint(x: f.maxX - full.pitch.width * 0.015, y: f.midY)
        let splitEdge = CGPoint(x: splitF.maxX - split.pitch.width * 0.015, y: splitF.midY)
        #expect(profile.letter(at: edge, in: full) == "f")
        #expect(profile.letter(at: splitEdge, in: split) == "g")

        var swipes = SwipeCalibration()
        let anchor = SwipeCalibration.Anchor(key: 6, dx: 0.1, dy: 0)
        for _ in 0..<4 { swipes.observe(anchors: [anchor], layout: .split, weight: 4) }
        let centers = split.swipeCenters
        #expect(swipes.adjustedCenters(centers, layout: .portrait) == centers)
        #expect(swipes.adjustedCenters(centers, layout: .landscape) == centers)
        #expect(swipes.adjustedCenters(centers, layout: .split) != centers)
    }

    @Test("Calibration saved before the split keyboard still loads")
    func olderCalibration() throws {
        let suite = "KeyboardSplitTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var taps = TapCalibration()
        for _ in 0..<8 { _ = taps.observe(.init(layout: .portrait, letter: "e", x: 0.1, y: 0), intended: "e") }
        var swipes = SwipeCalibration()
        for _ in 0..<4 { swipes.observe(anchors: [.init(key: 4, dx: 0.1, dy: 0)], layout: .portrait, weight: 4) }
        taps.saveLocal(defaults: defaults)
        swipes.saveLocal(to: defaults)
        for key in [TapCalibration.storageKey, SwipeCalibration.defaultsKey] {
            let saved = try #require(defaults.data(forKey: key))
            let fields = try #require(JSONSerialization.jsonObject(with: saved) as? [String: Any])
            // Nothing new is written until the split keyboard has learned something.
            #expect(Set(fields.keys) == ["portrait", "landscape"])
        }
        #expect(TapCalibration.loadLocal(defaults: defaults) == taps)
        #expect(SwipeCalibration.loadLocal(from: defaults) == swipes)

        _ = taps.observe(.init(layout: .split, letter: "e", x: 0.1, y: 0), intended: "e")
        swipes.observe(anchors: [.init(key: 4, dx: 0.1, dy: 0)], layout: .split, weight: 4)
        taps.saveLocal(defaults: defaults)
        swipes.saveLocal(to: defaults)
        #expect(TapCalibration.loadLocal(defaults: defaults) == taps)
        #expect(SwipeCalibration.loadLocal(from: defaults) == swipes)
    }

    @Test("Overlapping thumbs on both halves keep every letter in order")
    func overlappingThumbs() throws {
        for split in Self.splits {
            let grid = grid(split)
            var touches = TouchSequence<Int>()
            var typed = ""
            let document = KeyboardDocument(id: UUID(), revision: 1, before: "", after: "", hasSelection: false)
            for (id, letter) in "thebigdayhasbegun".enumerated() {
                let point = try center(letter, in: grid)
                typed += touches.takePendingForNewTouch().map(\.letter).joined()
                let cell = try #require(grid.letterCell(at: point))
                touches.begin(id, SwipeStroke(letter: cell.letter!, document: document, start: point, hit: cell.hit,
                                              pitch: grid.pitch, overlapped: !touches.isEmpty, allowsGlide: true))
                // The previous thumb lifts only after the next one has landed.
                if id > 0, let late = touches.end(id - 1, at: try center(Array("thebigdayhasbegun")[id - 1], in: grid)) {
                    typed += late.letter
                }
            }
            typed += touches.takePending().map(\.letter).joined()
            #expect(typed == "thebigdayhasbegun")
        }
    }

    @Test("Folding makes touches from the other arrangement start again")
    func foldingMidTouch() {
        let layout = KeyboardLayout.layout(for: .letters, hasGlobeKey: false)
        let full = KeyboardGrid(layout: layout, size: CGSize(width: 466, height: 215))
        #expect(!grid(KeyboardSplit()).matches(full))
        #expect(!grid(KeyboardSplit()).matches(grid(KeyboardSplit(repeatsMiddleLetters: true))))
        #expect(full.matches(KeyboardGrid(layout: layout, size: CGSize(width: 466, height: 215))))
        #expect(grid(KeyboardSplit()).matches(grid(KeyboardSplit())))
    }
}
