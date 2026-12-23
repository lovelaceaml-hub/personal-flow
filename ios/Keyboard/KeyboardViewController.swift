import KeyboardCore
import PersonalFlowContracts
import SwiftUI
import UIKit

/// Thin shell only — the keyboard's behaviour lives in the local `KeyboardCore` package.
///
/// Nothing here may load ML, ever: a keyboard extension has the tightest memory budget in
/// the system. It records and uploads its own dictations so nobody has to open the app
/// first. Retries belong to the app.
///
/// `UIInputViewAudioFeedback` is what makes `UIDevice.playInputClick()` audible at all —
/// without the conformance the call is a silent no-op, which looks like working code.
final class KeyboardViewController: UIInputViewController, KeyboardTextTarget, UIInputViewAudioFeedback {

    var enableInputClicksWhenVisible: Bool { true }

    private var dictation: KeyboardDictation?
    private var keyboardHost: UIViewController?
    /// Outlives a rebuilt keyboard view, and tells it when iPhone Duo opens, folds or turns.
    private let posture = KeyboardPosture()
    private var completedPreferenceTransfer = false
    private(set) var documentRevision = 0
    private var heightConstraint: NSLayoutConstraint?
    /// iOS first lays this view out as tall as the screen. Without a limit that stretches the keys for a moment.
    private var hostHeightLimit: NSLayoutConstraint?
    private var isOnScreen = false

    override func viewDidLoad() {
        super.viewDidLoad()

        // hasFullAccess is only meaningful once the view is loaded. Without it the shared
        // container is unreachable, and the UI says so rather than failing silently.
        _ = consumePreferenceTransfer()
        let dictation = KeyboardDictation(
            hasFullAccess: hasFullAccess,
            appGroup: AppGroup.probe(),
            target: self
        )
        self.dictation = dictation

        dictation.attachMicHost(view)
        installKeyboardHost(for: dictation)

        // A custom keyboard has no intrinsic height; without this it collapses to nothing.
        // The constraint is kept so the height can follow the device instead of being one
        // number that is right on exactly one phone.
        let constraint = view.heightAnchor.constraint(equalToConstant: fitHeight(to: view.bounds.width))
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
            rootView: KeyboardRootView(dictation: dictation, target: self, posture: posture)
        )
        root.view.backgroundColor = .clear
        addChild(root)
        view.addSubview(root.view)
        root.view.translatesAutoresizingMaskIntoConstraints = false
        let limit = root.view.heightAnchor.constraint(lessThanOrEqualToConstant: fitHeight(to: view.bounds.width))
        let bottom = root.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        bottom.priority = .required - 1
        hostHeightLimit = limit
        NSLayoutConstraint.activate([
            limit, bottom,
            root.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            root.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            root.view.topAnchor.constraint(equalTo: view.topAnchor)
        ])
        root.didMove(toParent: self)

        keyboardHost = root
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let changedPreferences = consumePreferenceTransfer()
        dictation?.refreshFromHost(hasFullAccess: hasFullAccess)
        if changedPreferences, let dictation {
            installKeyboardHost(for: dictation)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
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
    /// to refuse auto-insert once the cursor has been anywhere else.
    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        documentRevision += 1
        if isOnScreen { dictation?.hostFieldDidChange() }
    }

    /// Cursor moves do not always call textDidChange (a tap in the same field, for example).
    /// Counting them here stops auto-insert from landing at a position the user has left.
    override func selectionDidChange(_ textInput: (any UITextInput)?) {
        super.selectionDidChange(textInput)
        documentRevision += 1
        if isOnScreen { dictation?.hostFieldDidChange() }
    }

    /// The width is unknown until the first layout. Following it here sets the right height
    /// before anything is drawn, instead of correcting it on screen.
    override func viewWillLayoutSubviews() {
        if view.bounds.width > 0 { setHeight(fitHeight(to: view.bounds.width)) }
        super.viewWillLayoutSubviews()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        setHeight(fitHeight(to: size.width))
    }

    private func setHeight(_ height: CGFloat) {
        for constraint in [heightConstraint, hostHeightLimit] where constraint?.constant != height {
            constraint?.constant = height
        }
    }

    /// The system owns the area below the keys. Size the four rows from the available width.
    /// The arrangement is settled with the height, before layout, so the two change together.
    private func fitHeight(to width: CGFloat) -> CGFloat {
        posture.update(keyboardWidth: width, screen: view.window?.windowScene?.screen.bounds.size,
                       isPhone: traitCollection.userInterfaceIdiom == .phone)
        return KeyboardRootView.preferredHeight(for: width, posture: posture)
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
