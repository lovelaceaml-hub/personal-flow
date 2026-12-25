#if os(iOS)
import SwiftUI
import UIKit

/// Holds the keys, and takes them out of the keyboard's view when iOS lets the keyboard go.
///
/// iOS makes a new keyboard for each text field. It frees the old controller, but never its `UIInputView`: that view
/// and its own content view hold each other. Whatever is still inside stays in memory too, for as long as the process
/// lives: the keys, their word lists, and the microphone's page with a web process of its own.
@MainActor
public final class KeyboardHost {
    public let controller: UIViewController

    public init(_ keyboard: KeyboardRootView) {
        controller = UIHostingController(rootView: keyboard)
        controller.view.backgroundColor = .clear
    }

    isolated deinit { controller.view.removeFromSuperview() }
}
#endif
