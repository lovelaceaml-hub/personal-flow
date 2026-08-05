import KeyboardCore
import SwiftUI
import UIKit

/// Thin shell only — the keyboard's behaviour lives in the local `KeyboardCore` package.
/// Nothing here may import AppCore or any ML: a keyboard extension has the tightest memory
/// budget in the system and must stay a dumb, fast typing surface.
final class KeyboardViewController: UIInputViewController, KeyboardTextTarget {

    private var session: KeyboardSession?

    override func viewDidLoad() {
        super.viewDidLoad()

        // hasFullAccess is only meaningful once the view is loaded. Without it the shared
        // container is unreachable, and the UI says so rather than failing silently.
        let session = KeyboardSession(hasFullAccess: hasFullAccess)
        self.session = session

        let root = UIHostingController(rootView: KeyboardRootView(session: session, target: self))
        root.view.backgroundColor = .clear
        addChild(root)
        view.addSubview(root.view)
        root.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            root.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            root.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            root.view.topAnchor.constraint(equalTo: view.topAnchor),
            root.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        root.didMove(toParent: self)

        // A custom keyboard has no intrinsic height; without this it collapses to nothing.
        view.heightAnchor.constraint(equalToConstant: 260).isActive = true
    }

    // MARK: - KeyboardTextTarget

    func insertText(_ text: String) {
        textDocumentProxy.insertText(text)
    }

    func deleteBackward() {
        textDocumentProxy.deleteBackward()
    }

    // advanceToNextInputMode() is inherited from UIInputViewController and already
    // satisfies KeyboardTextTarget — redeclaring it would shadow the system implementation.

    var needsGlobeKey: Bool {
        needsInputModeSwitchKey
    }

    /// Recorded for the Phase 0B gate "keyboard availability in his real apps
    /// (secure/phone-pad fields documented)".
    var fieldDescription: String {
        let proxy = textDocumentProxy
        let type: String
        switch proxy.keyboardType ?? .default {
        case .default: type = "default"
        case .asciiCapable: type = "asciiCapable"
        case .numbersAndPunctuation: type = "numbersAndPunctuation"
        case .URL: type = "URL"
        case .numberPad: type = "numberPad"
        case .phonePad: type = "phonePad"
        case .namePhonePad: type = "namePhonePad"
        case .emailAddress: type = "emailAddress"
        case .decimalPad: type = "decimalPad"
        case .twitter: type = "twitter"
        case .webSearch: type = "webSearch"
        case .asciiCapableNumberPad: type = "asciiCapableNumberPad"
        @unknown default: type = "unknown"
        }
        return "\(type), secure: \(proxy.isSecureTextEntry)"
    }
}
