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
    /// Every letter key, including the repeats a split keyboard can have.
    let letterCells: [Cell]
    /// The main key for each letter.
    let letters: [String: CGRect]
    let hitAreas: [String: CGRect]
    private let halves: KeyboardSplit.Halves?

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
            && (arrangement == .full || size == other.size)
    }

    static func preferredHeight(width: CGFloat, arrangement: KeyboardArrangement = .full) -> CGFloat {
        guard width > 0 else { return 274 }
        if arrangement != .full { return 280 }
        if width > 600 { return 246 }
        return min(280, max(258, (width * 0.62).rounded()))
    }

    init(layout: KeyboardLayout, size: CGSize, arrangement: KeyboardArrangement = .full) {
        let size = CGSize(width: max(1, size.width), height: max(1, size.height))
        let step = size.height / 4
        let capHeight = step - min(step * 0.21, min(11, size.width * 0.025))
        self.arrangement = arrangement
        self.size = size
        if let split = arrangement.split {
            let halves = split.halves(width: size.width)
            self.halves = halves
            pitch = CGSize(width: halves.pitch, height: step)
            rows = Self.splitRows(layout, halves: halves, repeats: split.repeatsMiddleLetters,
                                  step: step, capHeight: capHeight)
        } else {
            halves = nil
            let edge = size.width * 0.015
            let gap = min(7, size.width * 0.0135)
            pitch = CGSize(width: (size.width - 2 * edge + gap) / 10, height: step)
            rows = Self.fullRows(layout, width: size.width, edge: edge, gap: gap, pitch: pitch.width,
                                 step: step, capHeight: capHeight)
        }
        letterCells = rows.joined().filter { $0.letter != nil }
        let main = letterCells.filter { !$0.isRepeat }.compactMap { cell in cell.letter.map { ($0, cell) } }
        letters = Dictionary(uniqueKeysWithValues: main.map { ($0.0, $0.1.face) })
        hitAreas = Dictionary(uniqueKeysWithValues: main.map { ($0.0, $0.1.hit) })
    }

    // MARK: - Full width

    private static func fullRows(_ layout: KeyboardLayout, width: CGFloat, edge: CGFloat, gap: CGFloat,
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
            return cells(caps, from: 0, to: width, row: i, step: step, capHeight: capHeight)
        }
    }

    // MARK: - Split

    /// The same keys as the ordinary keyboard, cut between T and Y, G and H, V and B. Both halves
    /// keep the ordinary stagger, so a letter sits where fingers expect it within its half.
    private static func splitRows(_ layout: KeyboardLayout, halves: KeyboardSplit.Halves, repeats: Bool,
                                  step: CGFloat, capHeight: CGFloat) -> [[Cell]] {
        let rightStart = 10 - halves.rightColumns
        return layout.rows.enumerated().map { i, row in
            var left = [Cap](), right = [Cap]()
            func addLeft(_ key: Key, _ column: CGFloat, _ columns: CGFloat = 1, isRepeat: Bool = false) {
                left.append(Cap(key: key, x: halves.leftX(column), width: columns * halves.pitch - halves.gap, isRepeat: isRepeat))
            }
            func addRight(_ key: Key, _ column: CGFloat, _ columns: CGFloat = 1, isRepeat: Bool = false) {
                right.append(Cap(key: key, x: halves.rightX(column), width: columns * halves.pitch - halves.gap, isRepeat: isRepeat))
            }
            /// Letters keep their column. `cut` is the first key of the right half.
            func addColumns(_ keys: ArraySlice<Key>, from first: CGFloat, cut: Int) {
                let column = { (j: Int) in first + CGFloat(j - keys.startIndex) }
                for j in keys.startIndex..<cut { addLeft(keys[j], column(j)) }
                if repeats {
                    addLeft(keys[cut], column(cut), isRepeat: true)
                    addRight(keys[cut - 1], column(cut - 1), isRepeat: true)
                }
                for j in cut..<keys.endIndex { addRight(keys[j], column(j)) }
            }
            /// Punctuation has no fixed column. It fills the space beside the outer key.
            func fill(_ keys: ArraySlice<Key>, from start: CGFloat, to end: CGFloat,
                      with add: (Key, CGFloat, CGFloat, Bool) -> Void) {
                let columns = (end - start) / CGFloat(keys.count)
                for (n, key) in keys.enumerated() { add(key, start + CGFloat(n) * columns, columns, false) }
            }
            let last = row.count - 1
            switch i {
            case 0, 1:
                addColumns(row[...], from: CGFloat(10 - row.count) / 2, cut: (row.count + 1) / 2)
            case 2:
                addLeft(row[0], 0, 1.5)
                if row.first == .shift {
                    addColumns(row[1..<last], from: 1.5, cut: 5)
                } else {
                    let cut = 1 + row.count / 2
                    fill(row[1..<cut], from: 1.5, to: halves.leftColumns, with: addLeft)
                    fill(row[cut..<last], from: rightStart, to: 8.5, with: addRight)
                }
                addRight(row[last], 8.5, 1.5)
            default:
                // A space key for each thumb, between the keys that keep their usual corners.
                let control: CGFloat = 1.15, returnColumns: CGFloat = 1.75
                let controls = CGFloat(row.count - 2)
                for j in 0..<(row.count - 2) { addLeft(row[j], CGFloat(j) * control, control) }
                addLeft(row[last - 1], controls * control, halves.leftColumns - controls * control)
                addRight(row[last - 1], rightStart, 10 - returnColumns - rightStart)
                addRight(row[last], 10 - returnColumns, returnColumns)
            }
            // A touch just inside the gap belongs to the key beside it. Nearer the hinge it does nothing.
            let slack = min(26, halves.pitch * 0.45), hingeSide = KeyboardSplit.hingeClearance / 2
            let leftEnd = min((left.last?.maxX ?? 0) + slack, halves.hinge - hingeSide)
            let rightEnd = max((right.first?.x ?? 0) - slack, halves.hinge + hingeSide)
            return cells(left, from: 0, to: leftEnd, row: i, step: step, capHeight: capHeight)
                + cells(right, from: rightEnd, to: halves.width, row: i, step: step, capHeight: capHeight)
        }
    }

    private struct Cap {
        let key: Key
        let x: CGFloat
        let width: CGFloat
        var isRepeat = false
        var maxX: CGFloat { x + width }
    }

    /// Divide each gap between keys at its midpoint. No dead strips or overlapping tap zones.
    private static func cells(_ caps: [Cap], from start: CGFloat, to end: CGFloat, row: Int,
                              step: CGFloat, capHeight: CGFloat) -> [Cell] {
        let centerY = (CGFloat(row) + 0.5) * step
        return caps.indices.map { j in
            let cap = caps[j]
            let left = j == 0 ? start : (caps[j - 1].maxX + cap.x) / 2
            let right = j == caps.count - 1 ? end : (cap.maxX + caps[j + 1].x) / 2
            return Cell(key: cap.key,
                        face: CGRect(x: cap.x, y: centerY - capHeight / 2, width: cap.width, height: capHeight),
                        hit: CGRect(x: left, y: CGFloat(row) * step, width: right - left, height: step),
                        isRepeat: cap.isRepeat)
        }
    }

    // MARK: - Swipe coordinates

    /// Letter centers in key widths and row heights, from A to Z. A split keyboard is measured with
    /// its gap closed, so every word keeps the shape it has on the ordinary keyboard.
    var swipeCenters: [CGPoint] {
        "abcdefghijklmnopqrstuvwxyz".compactMap { letter in
            letters[String(letter)].map { face in
                let center = CGPoint(x: face.midX, y: face.midY)
                guard let halves else { return scaled(center) }
                return closed(center, halves: halves, onLeft: center.x < halves.hinge, limit: nil)
            }
        }
    }

    /// The same measurement for a finger's path. Crossing the gap adds no distance, and a repeated
    /// letter counts as the one beside it unless the whole path stays on that half.
    func swipePath(_ points: [CGPoint]) -> [CGPoint] {
        guard let halves, let start = points.first else { return points.map(scaled) }
        let startsLeft = start.x < halves.hinge
        let crosses = points.contains { startsLeft ? $0.x >= halves.rightFaceStart : $0.x <= halves.leftFaceEnd }
        return points.map { point in
            let onLeft = crosses ? point.x < halves.hinge : startsLeft
            return closed(point, halves: halves, onLeft: onLeft, limit: crosses ? seam(at: point.y) : nil)
        }
    }

    private func scaled(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x / pitch.width, y: point.y / pitch.height)
    }

    /// The column where the halves meet: after T on the top row, half a column later below it.
    private func seam(at y: CGFloat) -> CGFloat {
        5 + 0.5 * min(1, max(0, y / pitch.height - 0.5))
    }

    private func closed(_ point: CGPoint, halves: KeyboardSplit.Halves, onLeft: Bool, limit: CGFloat?) -> CGPoint {
        let half = halves.gap / 2
        var column = onLeft ? (point.x - halves.leftX(0) + half) / halves.pitch
            : (point.x - halves.rightX(0) + half) / halves.pitch
        if let limit { column = onLeft ? min(column, limit) : max(column, limit) }
        return CGPoint(x: column, y: point.y / pitch.height)
    }
}
