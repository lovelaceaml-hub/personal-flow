import Foundation

/// What reading the selection produced.
public enum SelectionOutcome: Equatable, Sendable {
    /// Text worth rewriting. Carried verbatim.
    case text(String)
    /// Nothing was selected. Not an error — the commonest way to press the key by mistake.
    case empty
    case refused(SelectionRefusal)
}

public enum SelectionRefusal: String, Equatable, Sendable {
    /// macOS secure input is on, i.e. a password field somewhere has focus. Command Mode
    /// does not read, does not record, and does not paste. PLAN.md: "never auto-runs on
    /// empty/secure fields", and that gate belongs at the READ, not only at the paste —
    /// by the time we were pasting we would already have sent a password to a model.
    case secureInput
    /// Nothing is frontmost, so there is no selection and nowhere to put a rewrite.
    case noFrontmostApplication
}

/// Where the selection came from. Only used for the log and the checklist drills, but the
/// distinction is worth keeping: a fallback that has started firing everywhere means AX
/// has stopped working in an app that used to support it.
public enum SelectionSource: String, Equatable, Sendable {
    /// `kAXSelectedTextAttribute` on the focused element. Costs nothing and touches no
    /// clipboard.
    case accessibility
    /// A synthesised ⌘C with the whole pasteboard saved and put back.
    case copyFallback
}

public enum CommandPasteAction: Equatable, Sendable {
    /// Replace the selection: it is still selected, so a plain ⌘V overwrites it.
    case replace
    /// Put it on the clipboard and say so. Never a synthesised paste.
    case copyOnly(CommandPasteRefusal)
}

public enum CommandPasteRefusal: String, Equatable, Sendable {
    case secureInputActive
    /// He switched apps between speaking and the rewrite arriving. A dictation pastes into
    /// whatever is in front now, because a dictation only ADDS text. A command REPLACES a
    /// selection, so pasting into a different app would overwrite something that was never
    /// part of this command.
    case applicationChanged
    /// Same app, but what is highlighted NOW is not what the rewrite was made from. A
    /// command takes seconds; selecting something else while it works is ordinary, and
    /// pasting would replace text that was never part of the command and is recorded
    /// nowhere (found by review, 2026-08-06).
    case selectionChanged
    case noFrontmostApplication
}

/// Every decision around reading and replacing a selection, as pure functions.
///
/// The AppKit half — the Accessibility read, the synthesised ⌘C, the pasteboard — is a thin
/// shell in the executable target. Everything arguable lives here so `swift test` reaches
/// it, exactly as `ClipboardRestorePolicy` does for Phase 1's paste.
public enum SelectionCapturePolicy {

    /// How long to wait for a synthesised ⌘C to actually change the pasteboard.
    ///
    /// ⌘C is asynchronous in the same way ⌘V is, and this project has already measured how
    /// slow that can be: docs/HANDOFF.md, Phase 1 bug #3 — a COLD app took longer than
    /// 200 ms to handle its first paste, and the fix was to allow 1.5 s. The same class of
    /// app is exactly the one that needs this fallback (Electron, web views), so 1.2 s.
    /// Erring long costs a moment before the pill says "listening"; erring short reports
    /// "nothing was selected" about text that is plainly selected.
    public static let copyFallbackTimeout: TimeInterval = 1.2
    /// After giving up, keep watching this long for a LATE copy. The app may still be about
    /// to answer, and if it does, that answer lands on Anthony's clipboard — so the
    /// restore has to still be waiting for it.
    public static let copyFallbackLateGrace: TimeInterval = 1.5
    /// How often to look while waiting.
    public static let copyFallbackPollInterval: TimeInterval = 0.02

    /// Decide what the selection is, given what each reader produced.
    ///
    /// - Parameters:
    ///   - secureInputActive: `IsSecureEventInputEnabled()`, read at the moment of capture.
    ///   - frontmostBundleID: the app in front right now.
    ///   - accessibilityText: `kAXSelectedTextAttribute`, or nil when the read failed.
    ///   - copiedText: what a synthesised ⌘C put on the pasteboard, or nil when the
    ///     pasteboard never changed.
    public static func decideCapture(
        secureInputActive: Bool,
        frontmostBundleID: String?,
        accessibilityText: String?,
        copiedText: String?
    ) -> SelectionOutcome {
        if secureInputActive {
            return .refused(.secureInput)
        }
        guard frontmostBundleID != nil else {
            return .refused(.noFrontmostApplication)
        }
        // Accessibility first, and its answer wins when it has one: it is instant, and it
        // never touches the clipboard Anthony may be relying on.
        if let accessibilityText, !isBlank(accessibilityText) {
            return .text(accessibilityText)
        }
        if let copiedText, !isBlank(copiedText) {
            return .text(copiedText)
        }
        return .empty
    }

    /// Should the ⌘C fallback even be attempted?
    ///
    /// Only when Accessibility gave us nothing at all. An AX read that succeeded and
    /// returned "" means the app answered honestly that nothing is selected — copying on
    /// top of that would churn his clipboard to learn what we already know.
    public static func shouldTryCopyFallback(accessibilityText: String?) -> Bool {
        accessibilityText == nil
    }

    /// Decide whether the rewrite may replace the selection.
    ///
    /// - Parameters:
    ///   - frontmostBundleIDNow: re-read immediately before pasting, never cached.
    ///   - bundleIDAtCapture: what was in front when the selection was read.
    ///   - selectionNow: `kAXSelectedTextAttribute` read again immediately before pasting,
    ///     or nil when the app cannot answer. **nil means "cannot verify", not "changed"** —
    ///     the whole ⌘C-fallback class of apps (Electron, some web views) never answers,
    ///     and refusing there would leave Command Mode working only where AX works.
    ///   - selectionAtCapture: what the rewrite was actually made from.
    public static func decideReplace(
        secureInputActive: Bool,
        frontmostBundleIDNow: String?,
        bundleIDAtCapture: String?,
        selectionNow: String? = nil,
        selectionAtCapture: String? = nil
    ) -> CommandPasteAction {
        if secureInputActive {
            return .copyOnly(.secureInputActive)
        }
        guard let now = frontmostBundleIDNow else {
            return .copyOnly(.noFrontmostApplication)
        }
        guard now == bundleIDAtCapture else {
            return .copyOnly(.applicationChanged)
        }
        if let selectionNow, let selectionAtCapture, selectionNow != selectionAtCapture {
            return .copyOnly(.selectionChanged)
        }
        return .replace
    }

    /// The sentence Anthony sees when a rewrite was not pasted.
    public static func message(for refusal: CommandPasteRefusal) -> String {
        switch refusal {
        case .secureInputActive:
            return "A password field is active, so nothing was replaced. The rewrite is on "
                + "the clipboard — press ⌘V when you're ready."
        case .applicationChanged:
            return "You switched apps, so nothing was replaced. The rewrite is on the "
                + "clipboard — press ⌘V where you want it."
        case .selectionChanged:
            return "You selected something else while it was working, so nothing was "
                + "replaced. The rewrite is on the clipboard — press ⌘V where you want it."
        case .noFrontmostApplication:
            return "No app was in front, so nothing was replaced. The rewrite is on the "
                + "clipboard — press ⌘V where you want it."
        }
    }

    /// The sentence Anthony sees when the selection could not be read.
    public static func message(for refusal: SelectionRefusal) -> String {
        switch refusal {
        case .secureInput:
            return "A password field is active, so Command Mode didn't run. Nothing was "
                + "recorded and nothing was read."
        case .noFrontmostApplication:
            return "No app was in front, so there was nothing to rewrite."
        }
    }

    /// The sentence for "you held the key with nothing selected" — the commonest miss, and
    /// the one that most needs to say what to do instead.
    public static let nothingSelectedMessage =
        "Nothing was selected, so there was nothing to rewrite. Select some text first, "
        + "then hold Right ⌥ and say what to do with it."

    private static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
