import CoreGraphics
import Observation

/// Whether the keyboard is on iPhone Duo's open screen, held sideways. The extension keeps it current,
/// and the keyboard rearranges itself without losing what is being typed or dictated.
@MainActor @Observable
public final class KeyboardPosture {
    public private(set) var opensSideways = false

    public init() {}

    /// `screen` is the size of the window scene's screen, or nil before the keyboard has a window.
    public func update(keyboardWidth: CGFloat, screen: CGSize?, isPhone: Bool) {
        let now = KeyboardArrangement.opensSideways(isPhone: isPhone, screen: screen, keyboardWidth: keyboardWidth)
        if now != opensSideways { opensSideways = now }
    }
}
