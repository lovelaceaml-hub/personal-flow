import CoreGraphics

/// How the one keyboard is spread across the width it is given. Every key frame, touch area,
/// swipe path and VoiceOver element comes from the `KeyboardGrid` built for an arrangement.
enum KeyboardArrangement: Equatable, Sendable {
    case full
    case split(KeyboardSplit)

    var split: KeyboardSplit? {
        if case .split(let split) = self { return split }
        return nil
    }
}

/// Two halves that sit against the outer edges, with the hinge in the gap between them.
struct KeyboardSplit: Equatable, Sendable {
    /// The widest either half may be, so a thumb holding that edge reaches its innermost key.
    var reach: CGFloat = 342
    /// Repeats the letters beside the gap (T, G, V and Y, H, B) on the other half.
    var repeatsMiddleLetters = false
    /// Where the hinge crosses the keyboard. Nil when it is the middle of the keyboard.
    var hinge: CGFloat?

    /// Key faces stay this far from the hinge on each side, and touch areas half as far.
    static let hingeClearance: CGFloat = 28

    /// Measurements both halves share. A column is one letter pitch, counted from Q across to P
    /// as on the ordinary keyboard, so T ends at column 5 and Y starts there.
    struct Halves: Equatable, Sendable {
        let width: CGFloat
        let hinge: CGFloat
        let edge: CGFloat
        let gap: CGFloat
        let pitch: CGFloat
        /// The inner ends of the halves. G and V reach half a column further in than T does.
        let leftColumns: CGFloat
        let rightColumns: CGFloat

        /// The left edge of a key face that starts at a column, on each half.
        func leftX(_ column: CGFloat) -> CGFloat { edge + column * pitch }
        func rightX(_ column: CGFloat) -> CGFloat { width - edge + gap - (10 - column) * pitch }

        var leftFaceEnd: CGFloat { leftX(leftColumns) - gap }
        var rightFaceStart: CGFloat { rightX(10 - rightColumns) }
    }

    func halves(width: CGFloat) -> Halves {
        let hinge = hinge ?? width / 2
        let edge = width * 0.015
        let gap = min(7, width * 0.0135)
        let extra: CGFloat = repeatsMiddleLetters ? 1 : 0
        let left = 5.5 + extra, right = 5 + extra
        let clearance = edge + Self.hingeClearance
        let leftHalf = min(reach, hinge - clearance)
        let rightHalf = min(reach, width - hinge - clearance)
        let pitch = max(1, min((leftHalf + gap) / left, (rightHalf + gap) / right))
        return Halves(width: width, hinge: hinge, edge: edge, gap: gap, pitch: pitch,
                      leftColumns: left, rightColumns: right)
    }
}
