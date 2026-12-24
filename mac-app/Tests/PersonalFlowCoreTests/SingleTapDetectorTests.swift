import CoreGraphics
import Testing
@testable import PersonalFlowCore

@Suite("One tap of the command key")
struct SingleTapDetectorTests {
    @Test("A tap on its own fires once, after the time for a second tap")
    func fires() {
        var tap = SingleTapDetector()
        tap.keyDown(at: 1, alone: true)
        #expect(tap.keyUp(at: 1.1) == 1.5)
        #expect(tap.fires(at: 1.3) == false)
        #expect(tap.fires(at: 1.5) == true)
        #expect(tap.fires(at: 1.6) == false)
    }

    @Test("A double tap, a triple tap and tap-then-hold never fire")
    func otherGestures() {
        for secondRelease in [1.4, 2.5] {
            var tap = SingleTapDetector()
            tap.keyDown(at: 1, alone: true)
            _ = tap.keyUp(at: 1.1)
            tap.keyDown(at: 1.3, alone: true)
            #expect(tap.fires(at: 1.5) == false)
            #expect(tap.keyUp(at: secondRelease) == nil)
            #expect(tap.fires(at: secondRelease + 1) == false)
            tap.keyDown(at: secondRelease + 0.2, alone: true)
            #expect(tap.keyUp(at: secondRelease + 0.3) == nil)
        }
    }

    @Test("A hold never fires")
    func hold() {
        var tap = SingleTapDetector()
        tap.keyDown(at: 1, alone: true)
        #expect(tap.keyUp(at: 1.25) == nil)
        #expect(tap.fires(at: 3) == false)
    }

    @Test("Typing a special character, a shortcut or a click never fires, during the press or right after it")
    func specialCharacters() {
        var during = SingleTapDetector()
        during.keyDown(at: 1, alone: true)
        during.interrupt()
        #expect(during.keyUp(at: 1.1) == nil)
        #expect(during.fires(at: 2) == false)

        var after = SingleTapDetector()
        after.keyDown(at: 1, alone: true)
        _ = after.keyUp(at: 1.1)
        after.interrupt()
        #expect(after.fires(at: 2) == false)

        var together = SingleTapDetector()
        together.keyDown(at: 1, alone: false)
        #expect(together.keyUp(at: 1.1) == nil)
        #expect(together.fires(at: 2) == false)
    }

    @Test("The next tap counts again after an interrupted one")
    func recovers() {
        var tap = SingleTapDetector()
        tap.keyDown(at: 1, alone: true)
        tap.interrupt()
        _ = tap.keyUp(at: 1.1)
        tap.keyDown(at: 2, alone: true)
        #expect(tap.keyUp(at: 2.1) != nil)
        #expect(tap.fires(at: 2.6) == true)
    }
}

@Suite("The panel beside selected text")
struct RewritePanelRulesTests {
    @Test("Number keys, arrows, Return and Escape")
    func keys() {
        #expect(RewritePanelRules.key(for: 18, commandOrControl: false) == .choose(0))
        #expect(RewritePanelRules.key(for: 25, commandOrControl: false) == .choose(8))
        #expect(RewritePanelRules.key(for: 92, commandOrControl: false) == .choose(8))
        #expect(RewritePanelRules.key(for: 36, commandOrControl: false) == .confirm)
        #expect(RewritePanelRules.key(for: 53, commandOrControl: false) == .dismiss)
        #expect(RewritePanelRules.key(for: 18, commandOrControl: true) == nil)
        #expect(RewritePanelRules.key(for: 0, commandOrControl: false) == nil)
    }

    @Test("It stands under the text, above it near the bottom, and never leaves the screen")
    func place() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800), size = CGSize(width: 300, height: 200)
        #expect(RewritePanelRules.origin(size: size, near: CGRect(x: 100, y: 500, width: 80, height: 20), in: screen) == CGPoint(x: 100, y: 292))
        #expect(RewritePanelRules.origin(size: size, near: CGRect(x: 900, y: 50, width: 80, height: 20), in: screen) == CGPoint(x: 700, y: 78))
        // A selection as tall as the screen.
        #expect(RewritePanelRules.origin(size: size, near: CGRect(x: -20, y: -50, width: 80, height: 900), in: screen) == CGPoint(x: 0, y: 600))
        // A second screen to the left.
        let left = CGRect(x: -1000, y: 0, width: 1000, height: 800)
        #expect(RewritePanelRules.origin(size: size, near: CGRect(x: -100, y: 400, width: 10, height: 10), in: left) == CGPoint(x: -300, y: 192))
    }
}
