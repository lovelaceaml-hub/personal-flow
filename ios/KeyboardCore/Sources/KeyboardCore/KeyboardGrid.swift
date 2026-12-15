import CoreGraphics
import Foundation

/// One geometry for the key faces, button hit areas, VoiceOver and swipe recognizer.
struct KeyboardGrid {
    struct Cell {
        let key: Key
        let face: CGRect
        let hit: CGRect
    }

    let pitch: CGSize
    let rows: [[Cell]]
    let letters: [String: CGRect]
    let hitAreas: [String: CGRect]

    func letter(at point: CGPoint) -> String? {
        hitAreas.first { $0.value.contains(point) }?.key
    }

    static func preferredHeight(width: CGFloat) -> CGFloat {
        guard width > 0 else { return 274 }
        if width > 600 { return 246 }
        return min(280, max(258, (width * 0.62).rounded()))
    }

    init(layout: KeyboardLayout, size: CGSize) {
        let width = max(1, size.width)
        let height = max(1, size.height)
        let edge = width * 0.015
        let gap = min(7, width * 0.0135)
        let pitch = (width - 2 * edge + gap) / 10
        let regular = pitch - gap
        let step = height / 4
        self.pitch = CGSize(width: pitch, height: step)
        let capHeight = step - min(step * 0.21, min(11, width * 0.025))
        var faces = [String: CGRect]()
        var touches = [String: CGRect]()
        var result = [[Cell]]()

        for (i, row) in layout.rows.enumerated() {
            let centerY = (CGFloat(i) + 0.5) * step
            var caps = [CGRect]()
            func add(_ x: CGFloat, _ w: CGFloat) {
                caps.append(CGRect(x: x, y: centerY - capHeight / 2, width: w, height: capHeight))
            }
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
            var cells = [Cell]()
            for j in row.indices {
                let cap = caps[j]
                // Divide each gap at its midpoint. No dead strips or overlapping tap zones.
                let left = j == 0 ? 0 : (caps[j - 1].maxX + cap.minX) / 2
                let right = j == row.count - 1 ? width : (cap.maxX + caps[j + 1].minX) / 2
                let hit = CGRect(x: left, y: CGFloat(i) * step, width: right - left, height: step)
                cells.append(Cell(key: row[j], face: cap, hit: hit))
                if case .character(let letter) = row[j], letter.first?.isLetter == true {
                    faces[letter] = cap
                    touches[letter] = hit
                }
            }
            result.append(cells)
        }
        rows = result
        letters = faces
        hitAreas = touches
    }
}
