import KeyboardCore
import PersonalFlowContracts
import SwiftUI
import UIKit

/// Thin shell only — the keyboard's behaviour lives in the local `KeyboardCore` package.
///
/// Nothing here may load ML, ever: a keyboard extension has the tightest memory budget in
/// the system. Phase 3B did give it a network path — it records and uploads its own
/// dictations, because an extension that cannot upload cannot dictate without opening the
/// app first, which was the whole complaint. Retries still belong to the app.
///
/// `UIInputViewAudioFeedback` is what makes `UIDevice.playInputClick()` audible at all —
/// without the conformance the call is a silent no-op, which looks like working code.
final class KeyboardViewController: UIInputViewController, KeyboardTextTarget, UIInputViewAudioFeedback {

    var enableInputClicksWhenVisible: Bool { true }

    private var dictation: KeyboardDictation?
    private var keyboardHost: UIViewController?
    private var completedPreferenceTransfer = false
    private(set) var documentRevision = 0
    private var heightConstraint: NSLayoutConstraint?
    private var isOnScreen = false

    override func viewDidLoad() {
        super.viewDidLoad()

        // hasFullAccess is only meaningful once the view is loaded. Without it the shared
        // container is unreachable, and the UI says so rather than failing silently.
        _ = consumePreferenceTransfer()
        let dictation = KeyboardDictation(
            hasFullAccess: hasFullAccess,
            appGroup: AppGroup.probe(),
            documentID: { [weak self] in self?.documentID },
            documentRevision: { [weak self] in self?.documentRevision ?? 0 }
        )
        self.dictation = dictation

        dictation.attachMicHost(view)
        installKeyboardHost(for: dictation)

        // A custom keyboard has no intrinsic height; without this it collapses to nothing.
        // The constraint is kept so the height can follow the device instead of being one
        // number that is right on exactly one phone.
        let constraint = view.heightAnchor.constraint(equalToConstant: preferredHeight)
        constraint.priority = .required - 1        // let the system win during rotation
        constraint.isActive = true
        heightConstraint = constraint
    }

    private func consumePreferenceTransfer() -> Bool {
        guard !completedPreferenceTransfer, hasFullAccess,
              let bundleID = Bundle.main.bundleIdentifier,
              bundleID == KeyboardPreferenceTransfer.ownerKeyboardBundleID,
              let container = AppGroup.containerURL(),
              let receipt = try? KeyboardPreferenceTransfer.consume(
                in: container, keyboardBundleID: bundleID, hasFullAccess: hasFullAccess
              ) else { return false }
        completedPreferenceTransfer = true
        return receipt.imported > 0
    }

    private func installKeyboardHost(for dictation: KeyboardDictation) {
        if let keyboardHost {
            keyboardHost.willMove(toParent: nil)
            keyboardHost.view.removeFromSuperview()
            keyboardHost.removeFromParent()
        }
        let root = UIHostingController(
            rootView: KeyboardRootView(dictation: dictation, target: self)
            // A keyboard's `extensionContext.open` is refused, so SwiftUI `Link`s (the gear
            // key, Open App) would do nothing. Route them through the host instead.
            .environment(\.openURL, OpenURLAction { [weak self] url in
                self?.openContainingApp(url)
                return .handled
            })
        )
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

        keyboardHost = root
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        heightConstraint?.constant = preferredHeight
        let changedPreferences = consumePreferenceTransfer()
        dictation?.refreshFromHost(hasFullAccess: hasFullAccess)
        if changedPreferences, let dictation {
            installKeyboardHost(for: dictation)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        heightConstraint?.constant = preferredHeight
        isOnScreen = true
        dictation?.hostFieldDidChange()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isOnScreen = false
        dictation?.keyboardDidHide()
    }

    /// Called when the text input object OR the selection changes — a different field, a
    /// tap elsewhere in the same field, anything that moves the cursor. Dictation uses it
    /// to refuse auto-insert into a place he has since moved away from.
    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        documentRevision += 1
        if isOnScreen { dictation?.hostFieldDidChange(textRevision: documentRevision) }
    }

    /// Cursor moves do not always call textDidChange (a tap in the same field, for example).
    /// Counting them here stops auto-insert from landing at a position the user has left.
    override func selectionDidChange(_ textInput: (any UITextInput)?) {
        super.selectionDidChange(textInput)
        documentRevision += 1
        if isOnScreen { dictation?.hostFieldDidChange() }
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        heightConstraint?.constant = KeyboardRootView.preferredHeight(for: size.width)
    }

    /// The system owns the area below the keys. Size the four rows from the available width.
    private var preferredHeight: CGFloat {
        KeyboardRootView.preferredHeight(for: view.bounds.width)
    }

    /// Opens Personal Flow from the keyboard. The shared application object is off limits
    /// (unavailable in extensions) and `extensionContext.open` returns false for them, so
    /// this walks the responder chain to the host application object, the route iOS
    /// keyboards use to open their own app. Only our own `personalflow://` URLs go out.
    private func openContainingApp(_ url: URL) {
        guard url.scheme == "personalflow" else { return }
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        var responder: UIResponder? = self
        while let current = responder {
            if current !== self, current.responds(to: selector),
               let open = current as AnyObject as? NSObject {
                typealias OpenFn = @convention(c) (NSObject, Selector, URL, [String: Any], ((Bool) -> Void)?) -> Void
                let imp = open.method(for: selector)
                let fn = unsafeBitCast(imp, to: OpenFn.self)
                fn(open, selector, url, [:], nil)
                return
            }
            responder = current.next
        }
        extensionContext?.open(url, completionHandler: nil)
    }

    // MARK: - KeyboardTextTarget

    func insertText(_ text: String) {
        textDocumentProxy.insertText(text)
        documentRevision += 1
    }

    func deleteBackward() {
        textDocumentProxy.deleteBackward()
        documentRevision += 1
    }

    func moveCursor(by offset: Int) {
        textDocumentProxy.adjustTextPosition(byCharacterOffset: offset)
        // The keyboard's own trackpad moves the cursor, and UIKit may not call back for it.
        documentRevision += 1
    }

    // advanceToNextInputMode() is inherited from UIInputViewController and already
    // satisfies KeyboardTextTarget — redeclaring it would shadow the system implementation.

    var needsGlobeKey: Bool {
        needsInputModeSwitchKey
    }

    var textBeforeCursor: String? {
        textDocumentProxy.documentContextBeforeInput
    }

    var textAfterCursor: String? {
        textDocumentProxy.documentContextAfterInput
    }

    var documentID: UUID? {
        guard canInsert else { return nil }
        return KeyboardField.liveDocumentID(textDocumentProxy)
    }
    var selectedText: String? { textDocumentProxy.selectedText }
    var hasSelection: Bool { textDocumentProxy.selectedText?.isEmpty == false }

    var allowsSwipeTyping: Bool { KeyboardField.allowsSwipe(textDocumentProxy) }
    var allowsQuickText: Bool {
        guard textDocumentProxy.isSecureTextEntry != true else { return false }
        switch textDocumentProxy.keyboardType ?? .default {
        case .default, .asciiCapable: return true
        default: return false
        }
    }
    var allowsWordLearning: Bool {
        guard textDocumentProxy.isSecureTextEntry != true, textDocumentProxy.textContentType == nil,
              (textDocumentProxy.keyboardType ?? .default) == .default else { return false }
        return allowsSpellingCorrections
    }

    var allowsSpellingCorrections: Bool { textDocumentProxy.autocorrectionType != .no }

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
}
