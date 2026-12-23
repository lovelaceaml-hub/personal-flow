import CoreGraphics
import Observation

/// Whether the keyboard is on iPhone Duo's open screen, held sideways. The extension keeps it current,
/// and the keyboard rearranges itself without losing what is being typed or dictated.
@MainActor @Observable
public final class KeyboardPosture {
    /// The width of the open screen while the phone is held sideways, or nil in every other pose.
    /// iOS gives a custom keyboard only the middle 800 of its 951 points. Laying the keyboard out across
    /// the whole screen puts each key where Apple has it, and only blank margin falls outside.
    private(set) var openWidth: CGFloat?
    public var opensSideways: Bool { openWidth != nil }
    private(set) var opensUpright = false

    public init() {}

    /// `screen` is the size of the window scene's screen, or nil before the keyboard has a window.
    public func update(keyboardWidth: CGFloat, screen: CGSize?, isPhone: Bool) {
        let opens = KeyboardArrangement.opensSideways(isPhone: isPhone, screen: screen, keyboardWidth: keyboardWidth)
        let now = opens ? screen.map { max($0.width, $0.height) } : nil
        if now != openWidth { openWidth = now }
        let upright = !opens && isPhone && screen.map { $0.height > $0.width && KeyboardArrangement.isOpen($0) } == true
        if upright != opensUpright { opensUpright = upright }
    }
}
