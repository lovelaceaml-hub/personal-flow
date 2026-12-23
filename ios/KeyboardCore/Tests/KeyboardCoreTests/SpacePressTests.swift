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
