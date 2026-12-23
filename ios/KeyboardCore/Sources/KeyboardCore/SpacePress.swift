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

/// Every space key being pressed. A split keyboard has one for each thumb, and they can overlap.
struct SpacePresses {
    /// The right thumb's key on a split keyboard is the second one.
    enum Bar: CaseIterable { case first, second }

    private var presses: [Bar: SpacePress] = [:]

    var movesCursor: Bool { Bar.allCases.contains(where: movesCursor) }
    func movesCursor(_ bar: Bar) -> Bool { presses[bar]?.movesCursor == true }
    func isPressed(_ bar: Bar) -> Bool { presses[bar] != nil }

    /// A key went down. Returns true when the other thumb's space has to be typed first, as a held
    /// letter would be. While the other thumb moves the cursor, this press does nothing.
    mutating func begin(_ bar: Bar, at time: Date) -> Bool {
        var press = SpacePress(at: time)
        if movesCursor { _ = press.takeSpace() }
        let typesOther = takeHeld()
        presses[bar] = press
        return typesOther
    }

    mutating func slide(_ bar: Bar, to x: CGFloat, at time: Date) -> Int {
        presses[bar]?.slide(to: x, at: time) ?? 0
    }

    /// The next key landed first. True when a space is still waiting to be typed.
    mutating func takeHeld() -> Bool {
        for bar in Bar.allCases where presses[bar]?.takeSpace() == true { return true }
        return false
    }

    /// True when lifting this key types its space.
    mutating func lift(_ bar: Bar) -> Bool {
        presses[bar] == nil || presses[bar]?.takeSpace() == true
    }

    /// Returns whether this key had been moving the cursor.
    mutating func end(_ bar: Bar) -> Bool { presses.removeValue(forKey: bar)?.movesCursor == true }
}
