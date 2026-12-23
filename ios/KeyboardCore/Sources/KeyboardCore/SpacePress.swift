import CoreGraphics
import Foundation

/// One press of the space bar. A quick press is a space however far the thumb slips.
/// Holding the bar and then sliding moves the cursor, counted from where the slide took hold.
struct SpacePress {
    static let holdDelay: TimeInterval = 0.25
    static let slideToActivate: CGFloat = 18
    static let pointsPerCharacter: CGFloat = 9

    private let began: Date
    private var resting: CGFloat = 0
    private var anchor: CGFloat?
    private var characters = 0
    private(set) var typed = false

    var movesCursor: Bool { anchor != nil }

    init(at time: Date) { began = time }

    /// Returns how many characters the cursor should move for this sample.
    mutating func slide(to x: CGFloat, at time: Date) -> Int {
        if let anchor {
            let total = Int((x - anchor) / Self.pointsPerCharacter)
            defer { characters = total }
            return total - characters
        }
        guard !typed else { return 0 }
        guard time.timeIntervalSince(began) >= Self.holdDelay else {
            resting = x
            return 0
        }
        if abs(x - resting) > Self.slideToActivate { anchor = x }
        return 0
    }

    /// True once per press, at the lift or when the next letter lands, whichever is first.
    mutating func takeSpace() -> Bool {
        guard !typed, !movesCursor else { return false }
        typed = true
        return true
    }
}
