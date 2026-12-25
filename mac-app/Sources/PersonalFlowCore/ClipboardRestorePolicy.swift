import Foundation

/// A full snapshot of the pasteboard: EVERY item, EVERY type, as raw data.
///
/// Deliberately not "the string that was on the clipboard". If Anthony had an image, some
/// RTF, or a list of file URLs copied when he started dictating, a string-only save would
/// hand him back a broken clipboard afterwards — which is worse than not restoring at all.
public struct PasteboardSnapshot: Equatable, Sendable {
    /// `NSPasteboard.changeCount` at the moment of the snapshot.
    public let changeCount: Int
    public struct Entry: Equatable, Sendable {
        public let type: String
        public let data: Data

        public init(type: String, data: Data) {
            self.type = type
            self.data = data
        }
    }

    /// Each pasteboard item's types with their bytes, best type first.
    public let items: [[Entry]]

    public init(changeCount: Int, items: [[Entry]]) {
        self.changeCount = changeCount
        self.items = items
    }

    public var isEmpty: Bool { items.allSatisfy(\.isEmpty) }
}

/// What to do INSTEAD of pasting, when pasting is not allowed.
public enum CopyOnlyReason: String, Equatable, Sendable {
    /// macOS secure input is on (a password field somewhere has focus). Synthesising Cmd+V
    /// into it is both futile and unsafe, so the text goes to the clipboard and Anthony is
    /// told where to find it.
    case secureInputActive
    /// Nothing is frontmost to paste into (e.g. only the Desktop).
    case noFrontmostApplication
    /// He moved to another app during a long wait, so the text would land in the wrong place.
    case applicationChanged
    case shortcutUnavailable
}

public enum PasteAction: Equatable, Sendable {
    case paste
    case copyOnly(CopyOnlyReason)
}

/// What had the keyboard when the paste was sent, as far as Accessibility says.
public enum PasteTarget {
    /// Plain controls. Nothing typed goes into one. The list is short on purpose: a web area, a group, a table,
    /// an unknown role or no answer is not on it, because apps that take a paste describe themselves that way
    /// (a browser, a spreadsheet, a canvas editor), and those must keep working exactly as before.
    public static let rolesWithoutText: Set<String> = [
        "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXSlider",
    ]
    /// Not judged, only counted in the log, to see how often they occur before the list above grows.
    public static let rolesCounted: Set<String> = [
        "AXList", "AXTable", "AXOutline", "AXRow", "AXCell", "AXGroup", "AXWebArea", "AXScrollArea", "AXWindow",
        // A browser may call a drawing surface an image, and some of those take a paste.
        "AXImage",
    ]

    public static func isClearlyNotText(role: String?) -> Bool {
        role.map(rolesWithoutText.contains) ?? false
    }

    /// The role as it may be written to the log: one from the two lists, or nothing. An app chooses its own
    /// role names, so any other string is never logged.
    public static func loggedRole(_ role: String?) -> String? {
        role.flatMap { rolesWithoutText.contains($0) || rolesCounted.contains($0) ? $0 : nil }
    }
}

public struct PasteDecision: Equatable, Sendable {
    public let action: PasteAction
    /// The frontmost app changed between starting the recording and pasting. Not a veto —
    /// the app in front NOW is the one he is looking at — but it is logged (bundle id only)
    /// because "it pasted into the wrong window" is otherwise impossible to diagnose.
    public let frontmostAppChanged: Bool
    /// ⌘V was sent, but Accessibility named a focus that takes no text (`PasteTarget`). The words may have
    /// gone nowhere, so they stay on the clipboard and the person is told.
    public let noTextField: Bool

    public init(action: PasteAction, frontmostAppChanged: Bool, noTextField: Bool = false) {
        self.action = action
        self.frontmostAppChanged = frontmostAppChanged
        self.noTextField = noTextField
    }

    public var shouldPaste: Bool { action == .paste }

    /// The contract code this decision corresponds to, for logging. Nil when we pasted —
    /// and also nil for "nothing frontmost", which the taxonomy has no code for and which
    /// is not an error anyway (the text is safely on the clipboard).
    public var errorCode: ErrorCode? {
        switch action {
        case .paste, .copyOnly(.noFrontmostApplication), .copyOnly(.applicationChanged),
             .copyOnly(.shortcutUnavailable): return nil
        case .copyOnly(.secureInputActive): return .secureInputActive
        }
    }
}

public enum ClipboardRestoreDecision: Equatable, Sendable {
    /// The pasteboard is exactly as we left it → safe to put the old contents back.
    case restore
    /// Something else wrote to the pasteboard after we did (he copied something during the
    /// dictation). Restoring now would silently destroy his newer clipboard, so we don't.
    case skipUserChanged
    /// There was nothing on the pasteboard to begin with.
    case skipNothingSaved
}

/// Every decision around the Cmd+V paste, as pure functions.
///
/// The AppKit side of the paste (reading NSPasteboard, synthesising the keystroke) is a thin
/// shell in the executable target; all the judgement lives here so tests can reach it.
public enum ClipboardRestorePolicy {

    /// How long to wait after synthesising Cmd+V before restoring the old clipboard.
    ///
    /// **This is a correctness value, not a cosmetic one.** Cmd+V is asynchronous: the
    /// target app reads the pasteboard whenever it gets round to it. Restore too early and
    /// the app reads the RESTORED clipboard — so it pastes the user's previous clipboard
    /// contents instead of the dictation.
    ///
    /// 0.20 s was not enough. Anthony hit it on 2026-08-05 in Messages and in an Electron
    /// app, both on the FIRST dictation into each — a cold app takes far longer to handle
    /// its first paste than its second. 1.5 s clears that comfortably.
    ///
    /// The cost of waiting longer is only that the clipboard holds the dictated text for a
    /// moment, which is text he just chose to paste anyway. The `changeCount` guard still
    /// means anything he copies during the window wins and is never clobbered. Erring long
    /// is therefore strictly safer than erring short.
    public static let restoreDelay: TimeInterval = 1.5

    /// After this many seconds he has moved on, and a paste into a different app is a surprise.
    public static let longWait: TimeInterval = 5

    /// Decide what to do at paste time.
    ///
    /// - Parameters:
    ///   - secureInputActive: `IsSecureEventInputEnabled()`.
    ///   - frontmostBundleID: the app that is frontmost RIGHT NOW (re-read immediately
    ///     before pasting, never the value cached when recording started).
    ///   - bundleIDAtCaptureStart: what was frontmost when the recording began.
    ///   - waited: seconds between the end of speech and now.
    public static func decidePaste(
        secureInputActive: Bool,
        frontmostBundleID: String?,
        bundleIDAtCaptureStart: String?,
        waited: TimeInterval = 0
    ) -> PasteDecision {
        let changed = frontmostBundleID != bundleIDAtCaptureStart
        if secureInputActive {
            return PasteDecision(action: .copyOnly(.secureInputActive), frontmostAppChanged: changed)
        }
        guard frontmostBundleID != nil else {
            return PasteDecision(action: .copyOnly(.noFrontmostApplication), frontmostAppChanged: changed)
        }
        if changed, bundleIDAtCaptureStart != nil, waited > longWait {
            return PasteDecision(action: .copyOnly(.applicationChanged), frontmostAppChanged: true)
        }
        return PasteDecision(action: .paste, frontmostAppChanged: changed)
    }

    /// Decide whether the saved clipboard may be put back.
    ///
    /// - Parameters:
    ///   - saved: the snapshot taken BEFORE we wrote our text.
    ///   - changeCountAfterOurWrite: what `changeCount` became when we wrote our text.
    ///   - changeCountNow: `changeCount` at restore time.
    public static func decideRestore(
        saved: PasteboardSnapshot,
        changeCountAfterOurWrite: Int,
        changeCountNow: Int
    ) -> ClipboardRestoreDecision {
        // Order matters: "he copied something" wins even when we had nothing to restore,
        // so the log tells the truth about why nothing was put back.
        guard changeCountNow == changeCountAfterOurWrite else { return .skipUserChanged }
        guard !saved.isEmpty else { return .skipNothingSaved }
        return .restore
    }
}
