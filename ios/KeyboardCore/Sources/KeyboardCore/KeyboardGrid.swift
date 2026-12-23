import CoreGraphics
import Foundation

/// One geometry for the key faces, button hit areas, VoiceOver and swipe recognizer.
struct KeyboardGrid {
    struct Cell {
        let key: Key
        let face: CGRect
        let hit: CGRect
        /// A second copy of a middle letter, on the other half of a split keyboard.
        var isRepeat = false

        /// The letter this key types, when it is a letter key.
        var letter: String? {
            guard case .character(let text) = key, text.first?.isLetter == true else { return nil }
            return text
        }
    }

    let arrangement: KeyboardArrangement
    let size: CGSize
    let pitch: CGSize
    let rows: [[Cell]]
    /// Every letter key, including the second G and V of a split keyboard.
    let letterCells: [Cell]
    /// The main key for each letter.
    let letters: [String: CGRect]
    let hitAreas: [String: CGRect]
    private let open: OpenKeyboard?

    func letterCell(at point: CGPoint) -> Cell? {
        letterCells.first { $0.hit.contains(point) }
    }

    func letter(at point: CGPoint) -> String? {
        letterCell(at: point)?.letter
    }

    /// The key a touch belongs to when its letter is already known. Only a repeated letter has a choice.
    func cell(for letter: String, near point: CGPoint) -> Cell? {
        letterCells.filter { $0.letter == letter }.min {
            abs($0.face.midX - point.x) < abs($1.face.midX - point.x)
        }
    }

    /// Whether touches that began on another grid still mean the same thing on this one.
    func matches(_ other: KeyboardGrid) -> Bool {
        pitch == other.pitch && arrangement == other.arrangement
            && (arrangement == .standard || size == other.size)
    }

    static func preferredHeight(width: CGFloat, arrangement: KeyboardArrangement = .standard,
                                tallScreen: Bool = false) -> CGFloat {
        guard width > 0 else { return 274 }
        if arrangement != .standard { return OpenKeyboard.height }
        // Rows on the upright open iPhone Duo are 60 points apart, as Apple's are. Other wide screens are short.
        if width > 600 { return tallScreen ? 287 : 246 }
        return min(280, max(258, (width * 0.62).rounded()))
    }

    init(layout: KeyboardLayout, size: CGSize, arrangement: KeyboardArrangement = .standard) {
        let size = CGSize(width: max(1, size.width), height: max(1, size.height))
        self.arrangement = arrangement
        self.size = size
        if arrangement == .standard {
            let step = size.height / 4
            let capHeight = step - min(step * 0.21, min(11, size.width * 0.025))
            let edge = size.width * 0.015
            let gap = min(7, size.width * 0.0135)
            open = nil
            pitch = CGSize(width: (size.width - 2 * edge + gap) / 10, height: step)
            rows = Self.standardRows(layout, width: size.width, edge: edge, gap: gap, pitch: pitch.width,
                                     step: step, capHeight: capHeight)
        } else {
            let open = OpenKeyboard(size: size, split: arrangement == .split)
            self.open = open
            pitch = CGSize(width: open.pitch, height: open.rowPitch)
            rows = Self.openRows(layout, open, height: size.height, split: arrangement == .split)
        }
        letterCells = rows.joined().filter { $0.letter != nil }
        let main = letterCells.filter { !$0.isRepeat }.compactMap { cell in cell.letter.map { ($0, cell) } }
        letters = Dictionary(uniqueKeysWithValues: main.map { ($0.0, $0.1.face) })
        hitAreas = Dictionary(uniqueKeysWithValues: main.map { ($0.0, $0.1.hit) })
    }

    // MARK: - Every iPhone

    private static func standardRows(_ layout: KeyboardLayout, width: CGFloat, edge: CGFloat, gap: CGFloat,
                                     pitch: CGFloat, step: CGFloat, capHeight: CGFloat) -> [[Cell]] {
        let regular = pitch - gap
        return layout.rows.enumerated().map { i, row in
            var caps = [Cap]()
            func add(_ x: CGFloat, _ w: CGFloat) { caps.append(Cap(key: row[caps.count], x: x, width: w)) }
            switch i {
            case 0, 1:
                // Keep A halfway between Q and W, with the same pitch on all letter rows.
                let left = edge + CGFloat(10 - row.count) * pitch / 2
                for j in row.indices { add(left + CGFloat(j) * pitch, regular) }
            case 2:
                let side = width * 0.114
                let count = CGFloat(row.count - 2)
                let keyWidth = row.first == .shift ? regular : (width - 2 * (edge + side) - (count + 1) * gap) / count
                let left = (width - count * keyWidth - (count - 1) * gap) / 2
                add(edge, side)
                for j in 0..<(row.count - 2) { add(left + CGFloat(j) * (keyWidth + gap), keyWidth) }
                add(width - edge - side, side)
            default:
                let controls = row.count - 2
                let controlWidth = width * 0.1095
                let returnWidth = width * 0.233
                let spaceX = edge + CGFloat(controls) * (controlWidth + gap)
                for j in 0..<controls { add(edge + CGFloat(j) * (controlWidth + gap), controlWidth) }
                add(spaceX, width - edge - returnWidth - gap - spaceX)
                add(width - edge - returnWidth, returnWidth)
            }
            let top = CGFloat(i) * step
            return cells(caps, from: 0, to: width, faceY: top + (step - capHeight) / 2, faceHeight: capHeight,
                         hitY: top, hitHeight: step)
        }
    }

    // MARK: - iPhone Duo open on its side

    private static func openRows(_ layout: KeyboardLayout, _ open: OpenKeyboard, height: CGFloat, split: Bool) -> [[Cell]] {
        layout.rows.enumerated().map { i, row in
            var left = [Cap](), right = [Cap]()
            /// Letters keep the column they have from Q to P. Punctuation shares the room between Shift and Delete.
            func add(_ keys: ArraySlice<Key>, from first: CGFloat, columns: CGFloat, onRight: Bool, isRepeat: Bool) {
                let start = onRight ? open.rightX(first) : open.leftX(first)
                let step = (columns * open.pitch) / CGFloat(keys.count)
                let caps = keys.enumerated().map { n, key in
                    Cap(key: key, x: start + CGFloat(n) * step, width: step - open.gap, isRepeat: isRepeat && n == 0)
                }
                if onRight { right += caps } else { left += caps }
            }
            func addKeys(_ keys: ArraySlice<Key>, from first: CGFloat, columns: CGFloat) {
                guard split else { return add(keys, from: first, columns: columns, onRight: false, isRepeat: false) }
                let halves = OpenKeyboard.halves(keys)
                let shared = keys.count % 2 == 1
                let half = (columns + (shared ? 1 : 0)) / 2
                add(halves.left, from: first, columns: half, onRight: false, isRepeat: false)
                add(halves.right, from: first + columns - half, columns: half, onRight: true, isRepeat: shared)
            }
            let farEdge = open.width - open.margin
            switch i {
            case 0, 1:
                addKeys(row[...], from: CGFloat(10 - row.count) / 2, columns: CGFloat(row.count))
            case 2:
                left.append(Cap(key: row[0], x: open.margin, width: open.side))
                addKeys(row[1..<(row.count - 1)], from: 1.5, columns: 7)
                right.append(Cap(key: row[row.count - 1], x: farEdge - open.side, width: open.side))
            default:
                var end = farEdge
                for key in row.reversed().prefix(while: { $0 != .space }) {
                    let width = right.isEmpty ? open.corner : open.small
                    right.insert(Cap(key: key, x: end - width, width: width), at: 0)
                    end -= width + open.gap
                }
                var start = open.margin
                for key in row.prefix(while: { $0 != .space }) {
                    let width = left.isEmpty ? open.corner : open.small
                    left.append(Cap(key: key, x: start, width: width))
                    start += width + open.gap
                }
                // One Space for each thumb. The left one ends under T.
                left.append(Cap(key: .space, x: start, width: (split ? open.leftX(4) + open.key : end) - start))
                if split {
                    right.insert(Cap(key: .space, x: end - open.rightSpace, width: open.rightSpace, isRepeat: true), at: 0)
                }
            }
            // Rows meet halfway between their keys. The first and last reach the top and bottom of the key area.
            let faceY = open.firstRow + CGFloat(i) * open.rowPitch
            let between = (open.rowPitch - open.keyHeight) / 2
            let top = i == 0 ? 0 : faceY - between
            let bottom = i == layout.rows.count - 1 ? height : faceY + open.keyHeight + between
            func cells(_ caps: [Cap], from start: CGFloat, to end: CGFloat) -> [Cell] {
                Self.cells(caps, from: start, to: end, faceY: faceY, faceHeight: open.keyHeight,
                           hitY: top, hitHeight: bottom - top)
            }
            // Every row starts and ends at the same place, however far in its first key is.
            let start = open.margin - open.slack, end = farEdge + open.slack
            guard split else { return cells(left + right, from: start, to: end) }
            return cells(left, from: start, to: (left.last?.maxX ?? 0) + open.slack)
                + cells(right, from: (right.first?.x ?? 0) - open.slack, to: end)
        }
    }

    private struct Cap {
        let key: Key
        let x: CGFloat
        let width: CGFloat
        var isRepeat = false
        var maxX: CGFloat { x + width }
    }

    /// Divide each gap between keys at its midpoint. No dead strips between keys or overlapping tap zones.
    private static func cells(_ caps: [Cap], from start: CGFloat, to end: CGFloat, faceY: CGFloat,
                              faceHeight: CGFloat, hitY: CGFloat, hitHeight: CGFloat) -> [Cell] {
        caps.indices.map { j in
            let cap = caps[j]
            let left = j == 0 ? start : (caps[j - 1].maxX + cap.x) / 2
            let right = j == caps.count - 1 ? end : (cap.maxX + caps[j + 1].x) / 2
            return Cell(key: cap.key,
                        face: CGRect(x: cap.x, y: faceY, width: cap.width, height: faceHeight),
                        hit: CGRect(x: left, y: hitY, width: right - left, height: hitHeight),
                        isRepeat: cap.isRepeat)
        }
    }

    // MARK: - Swipe coordinates

    /// A finger's path in key widths and row heights.
    func swipePath(_ points: [CGPoint]) -> [CGPoint] { points.map(scaled) }

    /// The letter centers a path can be compared with, in the same measure. There is one set, except on
    /// a split keyboard when the path passes both copies of G or V and either could be meant.
    func swipeKeys(for points: [CGPoint]) -> [SwipeKeys] {
        let main = "abcdefghijklmnopqrstuvwxyz".compactMap { letters[String($0)].map(center) }
        guard main.count == 26, let first = points.first, let last = points.last else { return [SwipeKeys(main)] }
        var ways = [SwipeKeys(main)]
        for second in letterCells where second.isRepeat {
            guard let code = second.letter?.utf8.first else { continue }
            let index = Int(code) - 97
            let copies = [main[index], center(second.face)]
            func distance(_ point: CGPoint, _ copy: CGPoint) -> CGFloat {
                let point = scaled(point)
                return hypot(point.x - copy.x, point.y - copy.y)
            }
            func nearest(_ point: CGPoint) -> CGPoint { copies.min { distance(point, $0) < distance(point, $1) }! }
            let reach = copies.map { copy in points.map { distance($0, copy) }.min()! }
            // Both copies stay possible only when the path comes about as close to each.
            let possible = zip(copies, reach).filter { $0.1 <= reach.min()! + 0.6 }.map(\.0)
            ways = ways.flatMap { way in
                possible.map { copy in
                    var way = way
                    way.first[index] = nearest(first)
                    way.middle[index] = copy
                    way.last[index] = nearest(last)
                    return way
                }
            }
        }
        return ways
    }

    private func center(_ face: CGRect) -> CGPoint { scaled(CGPoint(x: face.midX, y: face.midY)) }

    private func scaled(_ point: CGPoint) -> CGPoint {
        guard let open else { return CGPoint(x: point.x / pitch.width, y: point.y / pitch.height) }
        return CGPoint(x: (point.x - open.margin + open.gap / 2) / open.pitch,
                       y: (point.y - open.firstRow - open.keyHeight / 2) / open.rowPitch + 0.5)
    }
}

/// Where each letter is for one swipe, from A to Z. A split keyboard has two copies of G and V, so a
/// word can start on one copy and end on the other. On every other keyboard the three sets are the same.
struct SwipeKeys: Equatable, Sendable {
    var first: [CGPoint]
    var middle: [CGPoint]
    var last: [CGPoint]

    init(_ centers: [CGPoint]) {
        first = centers
        middle = centers
        last = centers
    }

    var isComplete: Bool {
        [first, middle, last].allSatisfy { $0.count == 26 && $0.allSatisfy { $0.x.isFinite && $0.y.isFinite } }
    }

    /// The center for one key of a word given as letter indices.
    @inline(__always)
    func center(_ word: [UInt8], _ position: Int) -> CGPoint {
        let key = Int(word[position])
        if position == 0 { return first[key] }
        return position == word.count - 1 ? last[key] : middle[key]
    }

    func adjusted(by calibration: SwipeCalibration, layout: SwipeCalibration.Layout) -> SwipeKeys {
        var keys = self
        keys.first = calibration.adjustedCenters(first, layout: layout)
        keys.middle = calibration.adjustedCenters(middle, layout: layout)
        keys.last = calibration.adjustedCenters(last, layout: layout)
        return keys
    }
}
