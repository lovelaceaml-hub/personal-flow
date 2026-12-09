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
    /// Nil until `viewDidLoad` probes it. `AppGroup.Probe` has no public initialiser on
    /// purpose — the only honest way to get one is to actually try the container.
    private var appGroup: AppGroup.Probe?
    private var documentRevision = 0
    private var heightConstraint: NSLayoutConstraint?
    private var isOnScreen = false

    override func viewDidLoad() {
        super.viewDidLoad()

        // hasFullAccess is only meaningful once the view is loaded. Without it the shared
        // container is unreachable, and the UI says so rather than failing silently.
        let probe = AppGroup.probe()
        appGroup = probe
        let dictation = KeyboardDictation(
            instanceID: UUID(),
            hasFullAccess: hasFullAccess,
            appGroup: probe
        ) { [weak self] in self?.documentRevision ?? 0 }
        self.dictation = dictation

        dictation.attachMicHost(view)
        let root = UIHostingController(
            rootView: KeyboardRootView(
                dictation: dictation,
                target: self,
                diagnosticsText: { [weak self] in self?.diagnosticsLine ?? "" }
            )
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
        if dictation?.phase == .recording {
            dictation?.cancelDictation()
        }
    }

    /// Called when the text input object OR the selection changes — a different field, a
    /// tap elsewhere in the same field, anything that moves the cursor. Dictation uses it
    /// to refuse auto-insert into a place he has since moved away from.
    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        documentRevision += 1
    }

    /// Cursor moves do not always call textDidChange (a tap in the same field, for example).
    /// Counting them here stops auto-insert from landing at a position the user has left.
    override func selectionDidChange(_ textInput: (any UITextInput)?) {
        super.selectionDidChange(textInput)
        documentRevision += 1
    }

    /// One compact line: instance, Full Access, shared container, credentials, memory.
    /// Read through the ☰ button when a gate needs measuring; not shown by default.
    private var diagnosticsLine: String {
        let dictation = self.dictation
        return "full-access \(hasFullAccess ? "on" : "OFF")  "
            + "group \(appGroup?.availability.rawValue ?? "unprobed")  "
            + "keys \(dictation?.blocker == .notProvisioned ? "NO" : "yes")  "
            + "mem \(dictation?.memory.summary ?? MemoryProbe.current().summary)"
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        heightConstraint?.constant = preferredHeight
    }

    /// Four key rows plus the dictation bar. Proportional to the screen so it is not
    /// oversized on a small phone and not cramped on a large one, clamped either way.
    ///
    /// Phase 3B raised it: the bar above the keys is a 38pt control, not a 22pt caption,
    /// and taking that out of the key rows would have shrunk every key to pay for it.
    private var preferredHeight: CGFloat {
        let screen = view.window?.windowScene?.screen.bounds.height ?? UIScreen.main.bounds.height
        return min(360, max(290, screen * 0.40))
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
    }

    func deleteBackward() {
        textDocumentProxy.deleteBackward()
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

    var swipeDocumentID: UUID { textDocumentProxy.documentIdentifier }
    var swipeDocumentRevision: Int { documentRevision }

    var allowsSwipeTyping: Bool {
        if textDocumentProxy.autocorrectionType == .no { return false }
        switch textDocumentProxy.keyboardType ?? .default {
        case .default, .asciiCapable, .twitter, .webSearch: return true
        default: return false
        }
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
