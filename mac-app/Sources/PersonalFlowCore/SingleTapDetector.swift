import Foundation

/// Recognises one tap of the command key on its own. It never delays the other two gestures: it only looks at the
/// same presses and answers after the time for a second tap is over.
///
/// Any other key, modifier or click during the press or the wait makes it something else, such as a special
/// character typed with Option.
public struct SingleTapDetector: Sendable, Equatable {
    public let holdThreshold: TimeInterval
    public let window: TimeInterval

    private var downAt: Timestamp?
    private var mayCount = false
    private var lastReleaseAt: Timestamp?
    /// Kept as the moment itself. Taking the times apart again can fall just short of the window.
    private var firesAt: Timestamp?

    public init(holdThreshold: TimeInterval = 0.25, window: TimeInterval = 0.40) {
        self.holdThreshold = holdThreshold
        self.window = window
    }

    /// `alone` is false while another modifier is held.
    public mutating func keyDown(at now: Timestamp, alone: Bool) {
        // A press soon after the last one belongs to a double tap, whatever it turns into.
        mayCount = alone && (lastReleaseAt.map { now - $0 > window } ?? true)
        downAt = now
        firesAt = nil
    }

    /// When to ask `fires`, if this release ended a tap.
    public mutating func keyUp(at now: Timestamp) -> Timestamp? {
        defer { downAt = nil }
        lastReleaseAt = now
        guard mayCount, let downAt, now - downAt < holdThreshold else { return nil }
        firesAt = now + window
        return firesAt
    }

    public mutating func interrupt() {
        downAt = nil
        firesAt = nil
        mayCount = false
    }

    /// True once per tap, when nothing followed it.
    public mutating func fires(at now: Timestamp) -> Bool {
        guard let firesAt, now >= firesAt else { return false }
        self.firesAt = nil
        return true
    }
}

/// The hold, the double tap and the single tap of the command key, from the same presses. The first two are reported
/// at the press or release itself. Only the single tap waits.
public struct CommandKeyGestures: Sendable, Equatable {
    public enum Event: Equatable, Sendable { case down, up, doubleTap }

    private var pair: DoubleTapDetector
    private var single: SingleTapDetector

    public init(holdThreshold: TimeInterval = 0.25, window: TimeInterval = 0.40) {
        pair = DoubleTapDetector(holdThreshold: holdThreshold, window: window)
        single = SingleTapDetector(holdThreshold: holdThreshold, window: window)
    }

    /// `alone` is false while another modifier or a mouse button is held.
    public mutating func press(at now: Timestamp, alone: Bool) -> [Event] {
        pair.keyDown(at: now)
        single.keyDown(at: now, alone: alone)
        return [.down]
    }

    /// `askAt` is when to ask `tapped`, if this may have been a single tap.
    public mutating func release(at now: Timestamp, alone: Bool) -> (events: [Event], askAt: Timestamp?) {
        let isPair = pair.keyUp(at: now)
        if !alone { single.interrupt() }
        let askAt = single.keyUp(at: now)
        return (isPair ? [.up, .doubleTap] : [.up], isPair ? nil : askAt)
    }

    /// Another key was typed.
    public mutating func interrupt() {
        pair.interrupt()
        single.interrupt()
    }

    /// A click or another modifier. The double tap never minded those.
    public mutating func interruptSingle() { single.interrupt() }

    public mutating func tapped(at now: Timestamp) -> Bool { single.fires(at: now) }
}

/// The small panel beside selected text: which key means what, and where it stands.
public enum RewritePanelRules {
    public enum Key: Equatable, Sendable {
        /// The place in the list, from 0. Clean up is the first.
        case choose(Int)
        case up, down, confirm, dismiss
    }

    /// By place on the keyboard, so it works on every layout. A shortcut with Command or Control is nobody's choice.
    public static func key(for code: UInt16, commandOrControl: Bool) -> Key? {
        guard !commandOrControl else { return nil }
        if let digit = digits[code] { return .choose(digit - 1) }
        return switch code {
        case 126: .up
        case 125: .down
        case 36, 76: .confirm
        case 53: .dismiss
        default: nil
        }
    }

    private static let digits: [UInt16: Int] = [
        18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9,
        83: 1, 84: 2, 85: 3, 86: 4, 87: 5, 88: 6, 89: 7, 91: 8, 92: 9
    ]

    /// Under the text when there is room, otherwise above it, and always inside the screen.
    /// Coordinates start at the bottom left.
    public static func origin(size: CGSize, near text: CGRect, in screen: CGRect, gap: CGFloat = 8) -> CGPoint {
        let below = text.minY - gap - size.height
        let above = text.maxY + gap
        let y = below >= screen.minY ? below : above
        return CGPoint(x: min(max(text.minX, screen.minX), max(screen.minX, screen.maxX - size.width)),
                       y: min(max(y, screen.minY), max(screen.minY, screen.maxY - size.height)))
    }
}
