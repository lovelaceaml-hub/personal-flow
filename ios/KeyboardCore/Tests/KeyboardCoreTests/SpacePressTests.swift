import Foundation
import Testing
@testable import KeyboardCore

@Suite("Space bar")
struct SpacePressTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)
    private func after(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    @Test("A quick press is a space however far it slips")
    func quickSlip() {
        var press = SpacePress(at: start)
        #expect(press.slide(to: 40, at: after(0.12)) == 0)
        #expect(!press.movesCursor)
        let first = press.takeSpace(), second = press.takeSpace()
        #expect(first && !second)
    }

    @Test("Holding, then sliding, moves the cursor from where the slide took hold")
    func holdAndSlide() {
        var press = SpacePress(at: start)
        #expect(press.slide(to: 12, at: after(0.1)) == 0)
        #expect(press.slide(to: 20, at: after(0.3)) == 0)
        #expect(!press.movesCursor)
        #expect(press.slide(to: 31, at: after(0.35)) == 0)
        #expect(press.movesCursor)
        #expect(press.slide(to: 40, at: after(0.4)) == 1)
        #expect(press.slide(to: 41, at: after(0.4)) == 0)
        #expect(press.slide(to: 22, at: after(0.5)) == -2)
        let typed = press.takeSpace()
        #expect(!typed)
    }

    @Test("A space typed by the next letter cannot type again or move the cursor")
    func typedByNextLetter() {
        var press = SpacePress(at: start)
        let first = press.takeSpace()
        #expect(first)
        #expect(press.slide(to: 90, at: after(1)) == 0)
        let second = press.takeSpace()
        #expect(!press.movesCursor && !second)
    }
}

@Suite("Two space keys")
struct SpacePressesTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    @Test("Each thumb types its own space, even when they overlap")
    func overlapping() {
        var presses = SpacePresses()
        #expect(presses.begin(.first, at: start) == false)
        // The second key types the first one's space as it goes down, and its own when it lifts.
        #expect(presses.begin(.second, at: start.addingTimeInterval(0.05)) == true)
        #expect(presses.lift(.first) == false)
        #expect(presses.end(.first) == false)
        #expect(presses.isPressed(.second))
        #expect(presses.lift(.second) == true)
        #expect(presses.end(.second) == false)
        #expect(!presses.isPressed(.first) && !presses.isPressed(.second))
    }

    @Test("Either key moves the cursor, and the other thumb does not type meanwhile")
    func cursor() {
        for (bar, other) in [(SpacePresses.Bar.first, SpacePresses.Bar.second), (.second, .first)] {
            var presses = SpacePresses()
            _ = presses.begin(bar, at: start)
            #expect(presses.slide(bar, to: 0, at: start.addingTimeInterval(0.1)) == 0)
            #expect(presses.slide(bar, to: 20, at: start.addingTimeInterval(0.3)) == 0)
            #expect(presses.movesCursor(bar) && !presses.movesCursor(other) && presses.movesCursor)
            #expect(presses.slide(bar, to: 38, at: start.addingTimeInterval(0.4)) == 2)
            #expect(presses.begin(other, at: start.addingTimeInterval(0.5)) == false)
            #expect(presses.slide(other, to: 60, at: start.addingTimeInterval(0.9)) == 0)
            #expect(presses.lift(other) == false)
            #expect(presses.end(other) == false)
            #expect(presses.takeHeld() == false)
            #expect(presses.lift(bar) == false)
            #expect(presses.end(bar) == true)
            #expect(!presses.movesCursor)
        }
    }

    @Test("A letter that lands first takes the held space from either key, once")
    func nextLetter() {
        for bar in SpacePresses.Bar.allCases {
            var presses = SpacePresses()
            _ = presses.begin(bar, at: start)
            #expect(presses.takeHeld() == true)
            #expect(presses.takeHeld() == false)
            #expect(presses.lift(bar) == false)
        }
    }
}
