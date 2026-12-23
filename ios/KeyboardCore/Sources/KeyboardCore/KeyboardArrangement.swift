import CoreGraphics

/// How the one keyboard is spread across the width it is given. Every key frame, touch area,
/// swipe path and VoiceOver element comes from the `KeyboardGrid` built for an arrangement.
enum KeyboardArrangement: Equatable, Sendable {
    /// Every iPhone, including iPhone Duo closed, or open and upright.
    case standard
    /// iPhone Duo open and on its side, as Apple's Full keyboard.
    case wide
    /// iPhone Duo open and on its side, as Apple's Split keyboard.
    case split

    /// Saved as true once Split is chosen. Missing means Full.
    static let splitKey = "splitKeyboard"

    init(opensSideways: Bool, prefersSplit: Bool) {
        self = opensSideways ? (prefersSplit ? .split : .wide) : .standard
    }

    /// Only iPhone Duo, open and on its side, has a keyboard wide enough to split.
    /// The closed Duo on its side is as wide as the open one upright, so width alone cannot tell.
    static func opensSideways(isPhone: Bool, screen: CGSize?, keyboardWidth: CGFloat) -> Bool {
        guard isPhone, let screen else { return false }
        // The margin on the width also rejects the closed Duo while its new screen is still being reported.
        return isOpen(screen) && keyboardWidth > min(screen.width, screen.height) * 1.1
    }

    /// The open screen's short side is 669 points. The closed Duo's is 466, other iPhones' 440 or less.
    static func isOpen(_ screen: CGSize) -> Bool { min(screen.width, screen.height) > 560 }
}

/// Apple's keyboard on iPhone Duo, open and on its side, measured on its 951 point screen.
/// Everything across scales with the width, and everything down with the height of the keys.
struct OpenKeyboard: Equatable, Sendable {
    /// The whole keyboard, of which 47 points are above the keys. iOS adds a 16 point strip below a custom
    /// keyboard, so 4 more under the last row leave the 20 that Apple has there.
    static let height: CGFloat = 248
    private static let measured = CGSize(width: 951, height: 201)

    let width: CGFloat
    let margin: CGFloat
    /// How far past the outer and inner keys a touch still counts. Beyond it, a hand holding the
    /// phone or resting near the hinge does nothing.
    let slack: CGFloat
    /// A letter key, and the distance from one letter to the next.
    let key: CGFloat
    let pitch: CGFloat
    /// Shift and Delete, 123 and Return, then emoji, globe and dictation.
    let side: CGFloat
    let corner: CGFloat
    let small: CGFloat
    /// The right thumb's Space. The other Space fills the room it has.
    let rightSpace: CGFloat
    let keyHeight: CGFloat
    let rowPitch: CGFloat
    let firstRow: CGFloat

    init(size: CGSize, split: Bool) {
        let across = size.width / Self.measured.width, down = size.height / Self.measured.height
        width = size.width
        margin = 86 * across
        slack = 26 * across
        key = (split ? 45 : 67.5) * across
        // Q to P fills the width between the margins on the Full keyboard.
        pitch = split ? 57 * across : (width - 2 * margin - key) / 9
        side = (split ? 63 : 92) * across
        corner = (split ? 71 : 99) * across
        small = (split ? 45 : 62) * across
        rightSpace = 137 * across
        keyHeight = 38 * down
        rowPitch = 51.7 * down
        firstRow = 4 * down
    }

    var gap: CGFloat { pitch - key }
    var hinge: CGFloat { width / 2 }

    /// The left edge of a letter, by its column from Q (0) to P (9), counted from each outer edge.
    func leftX(_ column: CGFloat) -> CGFloat { margin + column * pitch }
    func rightX(_ column: CGFloat) -> CGFloat { width - margin - key - (9 - column) * pitch }

    /// The right edge of G and V, the innermost keys of the left half. The right half mirrors it.
    var leftEnd: CGFloat { leftX(4.5) + key }

    /// The keys of a row on each half. A row with a middle key has it on both, as Apple does with G and V.
    static func halves<Keys: RandomAccessCollection>(_ keys: Keys) -> (left: Keys.SubSequence, right: Keys.SubSequence) {
        (keys.prefix((keys.count + 1) / 2), keys.suffix((keys.count + 1) / 2))
    }
}
