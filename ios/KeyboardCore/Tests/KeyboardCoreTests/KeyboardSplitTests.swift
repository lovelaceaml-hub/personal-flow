import CoreGraphics
import Foundation
import Testing
@testable import KeyboardCore

@Suite("iPhone Duo open on its side")
struct KeyboardSplitTests {
    /// The whole screen, and a little less in case the system keeps room at the sides.
    private static let widths: [CGFloat] = [860, 890, 951]
    private static let open: [KeyboardArrangement] = [.wide, .split]
    private static let phone = KeyboardGrid(layout: .layout(for: .letters, hasGlobeKey: false),
                                            size: CGSize(width: 390, height: 215))

    private func grid(_ arrangement: KeyboardArrangement = .split, width: CGFloat = 951, plane: KeyboardPlane = .letters,
                      globe: Bool = false) -> KeyboardGrid {
        let height = KeyboardGrid.preferredHeight(width: width, arrangement: arrangement) - 47
        return KeyboardGrid(layout: .layout(for: plane, hasGlobeKey: globe, arrangement: arrangement),
                            size: CGSize(width: width, height: height), arrangement: arrangement)
    }

    private func center(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

    /// The copy of a letter on one half. Letters that appear once have only the main copy.
    private func face(_ letter: Character, right: Bool = false, in grid: KeyboardGrid) throws -> CGRect {
        let copies = grid.letterCells.filter { $0.letter == String(letter) }
        return try #require(right ? copies.last : copies.first).face
    }

    private func face(_ key: Key, last: Bool = false, in grid: KeyboardGrid) throws -> CGRect {
        let copies = grid.rows.joined().filter { $0.key == key }
        return try #require(last ? copies.last : copies.first).face
    }

    /// Apple's keyboard, measured from a straight-on screenshot to about 1.5 points.
    private func expect(_ value: CGFloat, _ apple: CGFloat, _ what: String) {
        #expect(abs(value - apple) <= 2.001, "\(what) is \(value), Apple's is \(apple)")
    }

    @Test("Split keys are where Apple puts them")
    func splitFrames() throws {
        let grid = grid(.split)
        for (letter, right, start) in [("q", false, 86), ("y", false, 593), ("a", false, 115), ("g", true, 565),
                                       ("z", false, 172), ("v", true, 565)] as [(Character, Bool, CGFloat)] {
            expect(try face(letter, right: right, in: grid).minX, start, "\(letter) start")
        }
        for (letter, right, end) in [("t", false, 360), ("p", false, 865), ("g", false, 389), ("l", false, 837),
                                     ("v", false, 389)] as [(Character, Bool, CGFloat)] {
            expect(try face(letter, right: right, in: grid).maxX, end, "\(letter) end")
        }
        #expect(grid.letterCells.allSatisfy { abs($0.face.width - 45) < 0.001 })
        #expect(abs(grid.pitch.width - 57) < 0.001)
        let shift = try face(.shift, in: grid), delete = try face(.backspace, in: grid)
        expect(shift.minX, 86, "Shift start"); expect(shift.width, 63, "Shift width")
        expect(delete.maxX, 865, "Delete end"); expect(delete.width, 63, "Delete width")
        let numbers = try face(.plane(.numbers, label: "123"), in: grid)
        expect(numbers.minX, 86, "123 start"); expect(numbers.width, 71, "123 width")
        expect(try face(.emoji, in: grid).width, 45, "emoji width")
        let left = try face(.space, in: grid), right = try face(.space, last: true, in: grid)
        expect(left.width, 132, "left Space width"); expect(left.maxX, 358, "left Space end")
        expect(right.minX, 590, "right Space start"); expect(right.width, 139, "right Space width")
        expect(try face(.dictation, in: grid).width, 45, "dictation width")
        let ret = try face(.return("return"), in: grid)
        expect(ret.width, 72, "Return width"); expect(ret.maxX, 865, "Return end")
    }

    @Test("Full keys are where Apple puts them")
    func fullFrames() throws {
        let grid = grid(.wide)
        #expect(grid.letterCells.count == 26)
        expect(try face("q", in: grid).minX, 86, "Q start")
        expect(try face("p", in: grid).maxX, 865, "P end")
        expect(try face("a", in: grid).minX, 86 + 39.5, "A start")
        expect(try face("q", in: grid).width, 67.5, "letter width")
        expect(grid.pitch.width, 79, "pitch")
        expect(try face(.shift, in: grid).width, 92, "Shift width")
        expect(try face(.backspace, in: grid).width, 92, "Delete width")
        expect(try face(.plane(.numbers, label: "123"), in: grid).width, 99, "123 width")
        expect(try face(.return("return"), in: grid).width, 99, "Return width")
        expect(try face(.emoji, in: grid).width, 62, "emoji width")
        expect(try face(.dictation, in: grid).width, 62, "dictation width")
        expect(try face(.space, in: grid).width, 410, "Space width")
    }

    @Test("Open and upright, rows are as far apart as Apple's")
    func uprightRows() {
        let height = KeyboardGrid.preferredHeight(width: 669, tallScreen: true)
        let rows = KeyboardGrid(layout: .layout(for: .letters, hasGlobeKey: true),
                                size: CGSize(width: 669, height: height - 47)).rows
        for i in 1..<4 { expect(rows[i][0].face.minY - rows[i - 1][0].face.minY, 60, "row \(i + 1) spacing") }
        // An iPhone on its side is as wide but much shorter.
        #expect(KeyboardGrid.preferredHeight(width: 678) == 246)
        #expect(KeyboardGrid.preferredHeight(width: 402, tallScreen: true) == KeyboardGrid.preferredHeight(width: 402))
    }

    @Test("Everything touchable is inside the 800 points iOS gives a custom keyboard")
    func insideTheExtension() {
        let visible: ClosedRange<CGFloat> = 75.5...875.5
        for arrangement in Self.open {
            for plane in KeyboardPlane.allCases {
                for cell in grid(arrangement, plane: plane, globe: true).rows.joined() {
                    #expect(visible.contains(cell.face.minX) && visible.contains(cell.face.maxX))
                }
            }
        }
        #if canImport(UIKit)
        for fit in [FoldSides.Fit.keys, .panel] {
            let sides = FoldSides.sides(fit, width: 951)
            #expect(visible.contains(sides.left.lowerBound) && visible.contains(sides.right.upperBound))
        }
        #endif
    }

    @Test("Rows are as tall and as far apart as Apple's")
    func rowHeights() {
        for arrangement in Self.open {
            let total = KeyboardGrid.preferredHeight(width: 951, arrangement: arrangement)
            #expect(total == 248)
            let rows = grid(arrangement).rows
            expect(47 + rows[0][0].face.minY, 50, "row 1 top")
            // With the 16 points iOS adds below, that is the 20 Apple leaves under row 4.
            expect(total - 47 - rows[3][0].face.maxY, 4, "room below row 4")
            #expect(rows.joined().allSatisfy { abs($0.face.height - 38) < 0.001 })
            for i in 1..<4 { #expect(abs(rows[i][0].face.minY - rows[i - 1][0].face.minY - 51.7) < 0.001) }
        }
    }

    @Test("Keys never overlap, and only the side margins and the gap at the hinge do nothing")
    func touchAreas() throws {
        for arrangement in Self.open {
            for width in Self.widths {
                for plane in KeyboardPlane.allCases {
                    for globe in [false, true] {
                        let grid = grid(arrangement, width: width, plane: plane, globe: globe)
                        // 26 points outside the 86 point margins on the 951 point screen.
                        let edge = 60 * width / 951
                        var y: CGFloat = 0
                        for row in grid.rows {
                            var x = edge, gaps = [(CGFloat, CGFloat)]()
                            #expect(abs(row[0].hit.minX - edge) < 0.001)
                            for cell in row {
                                #expect(cell.hit.minX >= x - 0.001)
                                if cell.hit.minX > x + 0.001 { gaps.append((x, cell.hit.minX)) }
                                #expect(cell.hit.insetBy(dx: -0.001, dy: -0.001).contains(cell.face))
                                // Apple's rows are 51.7 points apart, so every key is tall enough. The narrowest are 45 wide.
                                #expect(cell.hit.width >= 44 && cell.hit.height >= 44)
                                #expect(abs(cell.hit.minY - y) < 0.001)
                                x = cell.hit.maxX
                            }
                            #expect(abs(x - (width - edge)) < 0.001)
                            y = row[0].hit.maxY
                            if arrangement == .split {
                                #expect(gaps.count == 1)
                                let gap = try #require(gaps.first)
                                #expect(gap.0 < width / 2 - 40 && gap.1 > width / 2 + 40)
                            } else {
                                #expect(gaps.isEmpty)
                            }
                        }
                        #expect(abs(y - grid.size.height) < 0.001)
                    }
                }
            }
        }
    }

    @Test("A hand resting on the side margins types, swipes and teaches nothing")
    func restingHand() throws {
        for arrangement in Self.open {
            for width in Self.widths {
                let grid = grid(arrangement, width: width)
                let layout = TapCalibration.layout(grid), edge = 60 * width / 951
                // Keys learned as far toward the edge as they can be must not reach out either.
                var learned = TapCalibration()
                for letter in ["q", "a", "p", "l"] {
                    let x = letter == "q" || letter == "a" ? -0.2 : 0.2
                    for _ in 0..<16 { _ = learned.observe(.init(layout: layout, letter: letter, x: x, y: 0), intended: letter) }
                }
                for row in grid.rows {
                    let y = row[0].face.midY
                    for x in [0, 20, edge - 1, width - edge + 1, width - 20, width - 0.5] {
                        let point = CGPoint(x: x, y: y)
                        #expect(!grid.rows.joined().contains { $0.hit.contains(point) })
                        #expect(grid.letter(at: point) == nil && grid.letterCell(at: point) == nil)
                        #expect(learned.letter(at: point, in: grid) == nil)
                        for letter in ["q", "a", "p", "l"] {
                            #expect(TapCalibration.touchEvidence(letter: letter, point: point, grid: grid) == nil)
                        }
                    }
                }
                // Just inside the limit, A and L own the space beside them as Q and P do.
                for (letter, x) in [("q", edge + 1), ("a", edge + 1), ("p", width - edge - 1), ("l", width - edge - 1)] as [(Character, CGFloat)] {
                    let point = CGPoint(x: x, y: try face(letter, in: grid).midY)
                    #expect(grid.letter(at: point) == String(letter))
                    #expect(learned.letter(at: point, in: grid) == String(letter))
                }
            }
        }
    }

    @Test("A swipe already under way may pass through a margin or lift just inside it")
    func swipeThroughMargin() throws {
        let document = KeyboardDocument(id: UUID(), revision: 1, before: "", after: "", hasSelection: false)
        for arrangement in Self.open {
            let grid = grid(arrangement)
            let s = center(try face("s", in: grid)), q = center(try face("q", in: grid))
            let outside = CGPoint(x: 40, y: (s.y + q.y) / 2)
            func stroke(_ stops: [CGPoint]) throws -> SwipeStroke {
                var stroke = SwipeStroke(letter: "s", document: document, start: s, hit: try #require(grid.hitAreas["s"]),
                                         pitch: grid.pitch, overlapped: false, allowsGlide: true)
                for (a, b) in zip(stops, stops.dropFirst()) {
                    for step in 1...24 {
                        let t = CGFloat(step) / 24
                        stroke.advance(to: CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
                    }
                }
                return stroke
            }
            let through = try stroke([s, outside, q])
            let whole = try #require(through.pathForDecoding(in: grid, lift: q))
            #expect(whole == through.points && whole.contains { $0.x < 60 })
            // Lifting in the margin ends the word at the last point over the letters.
            let kept = try #require(try stroke([s, outside]).pathForDecoding(in: grid, lift: outside))
            #expect(try grid.letter(at: #require(kept.last)) != nil)
        }
    }

    @Test("G and V are on both halves, and nothing else is missing or repeated")
    func keys() {
        for plane in KeyboardPlane.allCases {
            let split = grid(.split, plane: plane, globe: true), full = grid(.wide, plane: plane, globe: true)
            for (halves, whole) in zip(split.rows, full.rows) {
                #expect(halves.filter { !$0.isRepeat }.map(\.key) == whole.map(\.key))
                #expect(whole.allSatisfy { !$0.isRepeat })
            }
        }
        let letters = grid(.split).rows
        func half(_ row: Int, right: Bool) -> [Key] {
            letters[row].filter { ($0.face.midX > 475.5) == right }.map(\.key)
        }
        func text(_ keys: [Key]) -> String {
            keys.compactMap { if case .character(let text) = $0 { text } else { nil } }.joined()
        }
        #expect((0..<3).map { text(half($0, right: false)) } == ["qwert", "asdfg", "zxcv"])
        #expect((0..<3).map { text(half($0, right: true)) } == ["yuiop", "ghjkl", "vbnm"])
        #expect(half(3, right: false) == [.plane(.numbers, label: "123"), .emoji, .space])
        #expect(half(3, right: true) == [.space, .dictation, .return("return")])
    }

    @Test("Other iPhones and the closed or upright Duo never get the dictation key")
    func ordinaryKeys() {
        let layout = KeyboardLayout.layout(for: .letters, hasGlobeKey: false)
        #expect(!layout.rows.joined().contains(.dictation))
    }

    @Test("Only the open screen on its side changes the keyboard")
    func poses() {
        let cases: [(String, phone: Bool, screen: CGSize?, width: CGFloat, expected: Bool)] = [
            ("closed", true, CGSize(width: 466, height: 678), 466, false),
            ("closed on its side", true, CGSize(width: 678, height: 466), 678, false),
            ("open upright", true, CGSize(width: 669, height: 951), 669, false),
            ("open on its side", true, CGSize(width: 951, height: 669), 951, true),
            ("open on its side, as iOS sizes a custom keyboard", true, CGSize(width: 951, height: 669), 800, true),
            ("turning, screen still reported upright", true, CGSize(width: 669, height: 951), 951, true),
            ("folding, screen still reported open", true, CGSize(width: 951, height: 669), 466, false),
            ("folding on its side, screen still reported open", true, CGSize(width: 951, height: 669), 678, false),
            ("half of the open screen", true, CGSize(width: 951, height: 669), 475, false),
            ("largest other iPhone", true, CGSize(width: 440, height: 956), 440, false),
            ("largest other iPhone on its side", true, CGSize(width: 956, height: 440), 956, false),
            ("small iPhone", true, CGSize(width: 320, height: 568), 320, false),
            ("iPad", false, CGSize(width: 1180, height: 820), 1180, false),
            ("no window yet", true, nil, 951, false),
            ("no width yet", true, CGSize(width: 951, height: 669), 0, false)
        ]
        for pose in cases {
            let result = KeyboardArrangement.opensSideways(isPhone: pose.phone, screen: pose.screen, keyboardWidth: pose.width)
            #expect(result == pose.expected, "\(pose.0)")
        }
        #expect(KeyboardArrangement(opensSideways: false, prefersSplit: true) == .standard)
        #expect(KeyboardArrangement(opensSideways: true, prefersSplit: false) == .wide)
        #expect(KeyboardArrangement(opensSideways: true, prefersSplit: true) == .split)
    }

    @Test("Opening, turning and folding is followed from the width and the screen")
    @MainActor func posture() {
        let posture = KeyboardPosture()
        #expect(!posture.opensSideways)
        let steps: [(CGSize, CGFloat, Bool)] = [
            (CGSize(width: 466, height: 678), 466, false), (CGSize(width: 669, height: 951), 669, false),
            (CGSize(width: 951, height: 669), 800, true), (CGSize(width: 678, height: 466), 678, false)
        ]
        for (screen, width, expected) in steps {
            posture.update(keyboardWidth: width, screen: screen, isPhone: true)
            #expect(posture.opensSideways == expected)
            // Laid out across the whole screen, not the narrower view, so keys land where Apple's do.
            #expect(posture.openWidth == (expected ? 951 : nil))
            #expect(posture.opensUpright == (width == 669))
        }
    }

    @Test("Full is used until Split is chosen, and the choice is remembered")
    func savedChoice() throws {
        let suite = "KeyboardSplitTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // Someone updating has other settings saved, and nothing for this one.
        defaults.set(-1, forKey: "keyboardAlignment")
        func arrangement() -> KeyboardArrangement {
            KeyboardArrangement(opensSideways: true, prefersSplit: defaults.bool(forKey: KeyboardArrangement.splitKey))
        }
        #expect(arrangement() == .wide)
        defaults.set(true, forKey: KeyboardArrangement.splitKey)
        #expect(arrangement() == .split)
        defaults.set(false, forKey: KeyboardArrangement.splitKey)
        #expect(arrangement() == .wide)
    }

    @Test("Both copies of G and V type their letter and teach the split keyboard")
    func repeatedTaps() throws {
        let grid = grid(.split)
        #expect(grid.letterCells.filter(\.isRepeat).compactMap(\.letter) == ["g", "v"])
        for letter in ["g", "v"] {
            for right in [false, true] {
                let face = try face(Character(letter), right: right, in: grid)
                let point = center(face)
                #expect(grid.letter(at: point) == letter)
                #expect(grid.cell(for: letter, near: point)?.face == face)
                #expect(TapCalibration().letter(at: point, in: grid) == letter)
                let evidence = try #require(TapCalibration.touchEvidence(letter: letter, point: point, grid: grid))
                #expect(abs(evidence.x) < 0.001 && evidence.layout == .split)
            }
        }
        #expect(TapCalibration.layout(self.grid(.wide)) == .landscape)
    }

    @Test("Each letter is matched where it is drawn, and Full spaces letters like every iPhone")
    func swipeCenters() throws {
        let ordinary = try #require(Self.phone.swipeKeys(for: []).first).middle
        let wide = grid(.wide), centers = try #require(wide.swipeKeys(for: []).first).middle
        #expect(centers.count == 26)
        for i in centers.indices {
            #expect(abs((centers[i].x - centers[0].x) - (ordinary[i].x - ordinary[0].x)) < 0.001)
            #expect(abs(centers[i].y - ordinary[i].y) < 0.001)
        }
        let split = grid(.split)
        for (letter, index) in [("g", 6), ("v", 21)] as [(Character, Int)] {
            for right in [false, true] {
                let point = center(try face(letter, right: right, in: split))
                // A path resting on one copy can only mean that copy.
                let ways = split.swipeKeys(for: [point, point])
                #expect(ways.count == 1)
                let mapped = try #require(split.swipePath([point]).first)
                for keys in try [#require(ways.first).first, #require(ways.first).middle, #require(ways.first).last] {
                    #expect(hypot(mapped.x - keys[index].x, mapped.y - keys[index].y) < 0.001)
                }
            }
        }
    }

    /// A finger's path in small steps, starting on the given copies of G and V.
    private func swipe(_ word: String, right copies: Set<Character>, in grid: KeyboardGrid) throws -> [CGPoint] {
        let stops = try word.map { center(try face($0, right: copies.contains($0), in: grid)) }
        var path = [stops[0]]
        for (a, b) in zip(stops, stops.dropFirst()) {
            for step in 1...24 {
                let t = CGFloat(step) / 24
                path.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        return path
    }

    @Test("Swiped words are read across the gap, from either G or V")
    func swipesAcrossTheGap() throws {
        let words = ["hello", "world", "good", "morning", "the", "keyboard", "thing", "bring", "very", "about",
                     "people", "notebook", "right", "every", "water", "house", "great", "again", "voice", "never",
                     "give", "have", "night", "over", "love", "vote", "glad", "going"]
        for width in Self.widths {
            let grid = grid(.split, width: width)
            for word in words {
                let expected = try #require(read(try swipe(word, right: [], in: Self.phone), in: Self.phone).first)
                let repeated = Set(word).intersection(["g", "v"])
                for copies in repeated.isEmpty ? [Set<Character>()] : [[], repeated] {
                    let result = read(try swipe(word, right: copies, in: grid), in: grid)
                    #expect(result.first == expected,
                            "\(word) at \(width) with \(copies.isEmpty ? "left" : "right") copies gave \(result)")
                }
            }
        }
    }

    private func read(_ points: [CGPoint], in grid: KeyboardGrid) -> [String] {
        SwipeDecoder.english.bestMatch(for: grid.swipePath(points), among: grid.swipeKeys(for: points)).candidates.map(\.word)
    }

    @Test("Both copies of a letter are considered only when a path passes both")
    func possibleKeys() throws {
        let split = grid(.split), wide = grid(.wide)
        func ways(_ word: String, right: Set<Character> = [], in grid: KeyboardGrid) throws -> Int {
            grid.swipeKeys(for: try swipe(word, right: right, in: grid)).count
        }
        #expect(try ways("we", in: split) == 1)
        #expect(try ways("fall", in: split) > 1)
        #expect(try ways("fall", in: wide) == 1)
        #expect(try ways("fall", in: Self.phone) == 1)
    }

    @Test("A word can start on one G and end on the other")
    func mixedCopies() throws {
        let grid = grid(.split)
        let left = try swipe("goin", right: [], in: grid), right = center(try face("g", right: true, in: grid))
        let from = try #require(left.last)
        let path = left + (1...24).map { step in
            let t = CGFloat(step) / 24
            return CGPoint(x: from.x + (right.x - from.x) * t, y: from.y + (right.y - from.y) * t)
        }
        #expect(read(path, in: grid).first == "going")
    }

    @Test("Calibration from one arrangement never moves a key on the other")
    func separateCalibration() throws {
        let split = grid(.split), full = Self.phone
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
        let centers = try #require(split.swipeKeys(for: []).first).middle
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
        let grid = grid(.split)
        let word = Array("thebigdayhasbegun")
        func point(_ i: Int) throws -> CGPoint { center(try face(word[i], right: i % 2 == 1, in: grid)) }
        var touches = TouchSequence<Int>()
        var typed = ""
        let document = KeyboardDocument(id: UUID(), revision: 1, before: "", after: "", hasSelection: false)
        for id in word.indices {
            let point = try point(id)
            typed += touches.takePendingForNewTouch().map(\.letter).joined()
            let cell = try #require(grid.letterCell(at: point))
            touches.begin(id, SwipeStroke(letter: cell.letter!, document: document, start: point, hit: cell.hit,
                                          pitch: grid.pitch, overlapped: !touches.isEmpty, allowsGlide: true))
            // The previous thumb lifts only after the next one has landed.
            if id > 0, let late = touches.end(id - 1, at: try self.center(face(word[id - 1], right: (id - 1) % 2 == 1, in: grid))) {
                typed += late.letter
            }
        }
        typed += touches.takePending().map(\.letter).joined()
        #expect(typed == String(word))
    }

    @Test("Folding makes touches from the other arrangement start again")
    func foldingMidTouch() {
        let layout = KeyboardLayout.layout(for: .letters, hasGlobeKey: false)
        let full = KeyboardGrid(layout: layout, size: CGSize(width: 466, height: 215))
        #expect(!grid(.split).matches(full))
        #expect(!grid(.split).matches(grid(.wide)))
        #expect(full.matches(KeyboardGrid(layout: layout, size: CGSize(width: 466, height: 215))))
        #expect(grid(.split).matches(grid(.split)))
    }
}
