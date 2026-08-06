import KeyboardCore
import SwiftUI
import UIKit

/// Thin shell only — the keyboard's behaviour lives in the local `KeyboardCore` package.
/// Nothing here may import AppCore or any ML: a keyboard extension has the tightest memory
/// budget in the system and must stay a dumb, fast typing surface. It also owns no network
/// path at all; dictation is asked for through the App Group and performed by the app.
/// `UIInputViewAudioFeedback` is what makes `UIDevice.playInputClick()` audible at all —
/// without the conformance the call is a silent no-op, which looks like working code.
final class KeyboardViewController: UIInputViewController, KeyboardTextTarget, UIInputViewAudioFeedback {

    var enableInputClicksWhenVisible: Bool { true }


    private var session: KeyboardSession?
    private var heightConstraint: NSLayoutConstraint?
    private var isOnScreen = false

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
        // The constraint is kept so the height can follow the device instead of being one
        // number that is right on exactly one phone.
        let constraint = view.heightAnchor.constraint(equalToConstant: preferredHeight)
        constraint.priority = .required - 1        // let the system win during rotation
        constraint.isActive = true
        heightConstraint = constraint
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isOnScreen = true
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isOnScreen = false
    }

    /// Called when the text input object OR the selection changes — a different field, a
    /// tap elsewhere in the same field, anything that moves the cursor. The session uses it
    /// to refuse auto-insert into a place he has since moved away from.
    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        session?.noteDocumentChanged()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        heightConstraint?.constant = preferredHeight
    }

    /// Four key rows plus the status line. Proportional to the screen so it is not
    /// oversized on a small phone and not cramped on a large one, clamped either way.
    private var preferredHeight: CGFloat {
        let screen = view.window?.windowScene?.screen.bounds.height ?? UIScreen.main.bounds.height
        return min(300, max(230, screen * 0.32))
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

    var textBeforeCursor: String? {
        textDocumentProxy.documentContextBeforeInput
    }

    var autocapitalization: TypingBehavior.Autocapitalization {
        switch textDocumentProxy.autocapitalizationType ?? .sentences {
        case .none: return .none
        case .words: return .words
        case .allCharacters: return .allCharacters
        case .sentences: return .sentences
        @unknown default: return .sentences
        }
    }

    var returnKeyLabel: String {
        switch textDocumentProxy.returnKeyType ?? .default {
        case .go: return "go"
        case .google, .search, .yahoo: return "search"
        case .join: return "join"
        case .next: return "next"
        case .route: return "route"
        case .send: return "send"
        case .done: return "done"
        case .continue: return "continue"
        case .emergencyCall: return "call"
        case .default: return "return"
        @unknown default: return "return"
        }
    }

    var canInsert: Bool {
        // `insertText` is a silent no-op with no live input session, so an auto-insert that
        // did not check would report success and lose the text.
        isOnScreen && isViewLoaded && view.window != nil
    }

    func playClick() {
        // Honours the user's "Keyboard Clicks" setting on its own — this is silent when he
        // has them off, which is the behaviour Apple's keyboard has.
        UIDevice.current.playInputClick()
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
