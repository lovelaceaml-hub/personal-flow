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

        let root = UIHostingController(
            rootView: KeyboardRootView(
                dictation: dictation,
                target: self,
                diagnosticsText: { [weak self] in self?.diagnosticsLine ?? "" }
            )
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
        writeKeyboardSmokeAck()
    }

    private func writeKeyboardSmokeAck() {
        guard hasFullAccess, let container = AppGroup.containerURL() else { return }
        let requestURL = container.appendingPathComponent("smoke-request.json", isDirectory: false)
        guard let requestData = try? Data(contentsOf: requestURL),
              let request = try? JSONSerialization.jsonObject(with: requestData) as? [String: Any],
              let nonce = request["nonce"] as? String else { return }
        let url = container.appendingPathComponent("keyboard-smoke-ack.json", isDirectory: false)
        var generation = 1
        if let data = try? Data(contentsOf: url),
           let raw = try? JSONSerialization.jsonObject(with: data),
           let object = raw as? [String: Any],
           let previous = object["generation"] as? Int {
            generation = previous + 1
        }
        let payload: [String: Any] = [
            "generation": generation,
            "nonce": nonce,
            "display_name": PFIdentity.current?.displayName ?? "Unconfigured Personal Flow"
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: []) else { return }
        try? AppGroupIO.writeAtomically(data, to: url)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isOnScreen = false
        // A keyboard that leaves the screen while capturing would otherwise hold the
        // microphone — and the orange indicator — with no visible way to stop it. The
        // recording is thrown away rather than sent, because he did not finish it.
        //
        // `.preparing` counts, and that is the whole point of routing through
        // `stopIfCapturing`: the first-ever tap sits in `.preparing` behind the system
        // microphone alert, and a check for `.recording` alone would sail straight past it.
        // An upload already in flight is deliberately left running. (Phase 3B review.)
        dictation?.stopIfCapturing()
    }

    /// Called when the text input object OR the selection changes — a different field, a
    /// tap elsewhere in the same field, anything that moves the cursor. Dictation uses it
    /// to refuse auto-insert into a place he has since moved away from.
    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        documentRevision += 1
    }

    /// One compact line: instance, Full Access, shared container, credentials, memory.
    /// Read through the ☰ button when a gate needs measuring; not shown by default.
    private var diagnosticsLine: String {
        let dictation = self.dictation
        return "full-access \(hasFullAccess ? "on" : "OFF")  "
            + "group \(appGroup?.availability.rawValue ?? "unprobed")  "
            + "paired \(dictation?.blocker == .notPaired ? "NO" : "yes")  "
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
        return min(330, max(262, screen * 0.36))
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
