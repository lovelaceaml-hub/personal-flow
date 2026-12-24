import Foundation

/// The paste Backtrack would undo: where it landed and exactly what it inserted.
/// Recorded by `Paster` only when it actually synthesised ⌘V (never for copy-only).
public struct BacktrackTarget: Equatable, Sendable {
    public let requestID: UUID
    public let bundleID: String
    public let processID: Int32
    public let pastedText: String

    public init(requestID: UUID, bundleID: String, processID: Int32, pastedText: String) {
        self.requestID = requestID
        self.bundleID = bundleID
        self.processID = processID
        self.pastedText = pastedText
    }
}

/// What is true right now, read just before Backtrack would send ⌘Z.
public struct BacktrackObservation: Equatable, Sendable {
    public var secureInputActive: Bool
    public var frontmostBundleID: String?
    public var frontmostProcessID: Int32?
    /// Is the focused element the same one we pasted into? nil when AX cannot say.
    public var sameFocusedElement: Bool?
    /// Length of the current selection in the focused field. nil when unreadable.
    public var selectionLength: Int?
    /// The `pastedText.utf16.count` characters immediately before the caret. nil when the
    /// field's value or caret cannot be read.
    public var textBeforeCaret: String?
    /// AX reports both offsets in UTF-16 units. Only counts survive the read.
    public var caretOffset: Int? = nil
    public var fieldLength: Int? = nil

    public init(
        secureInputActive: Bool,
        frontmostBundleID: String?,
        frontmostProcessID: Int32?,
        sameFocusedElement: Bool?,
        selectionLength: Int?,
        textBeforeCaret: String?
    ) {
        self.secureInputActive = secureInputActive
        self.frontmostBundleID = frontmostBundleID
        self.frontmostProcessID = frontmostProcessID
        self.sameFocusedElement = sameFocusedElement
        self.selectionLength = selectionLength
        self.textBeforeCaret = textBeforeCaret
    }
}

public enum BacktrackRefusal: String, Equatable, Sendable {
    case secureInputActive
    /// We have no record of actually pasting this dictation (it went copy-only, or never).
    case noRecordedPaste
    case differentDictation
    case applicationChanged
    case focusChanged
    /// The caret no longer sits right after our pasted text: he typed, moved, or selected.
    case fieldEdited
    /// AX cannot show us the field, so we cannot prove ⌘Z would undo OUR paste.
    case unverifiable
}

public enum BacktrackDecision: Equatable, Sendable {
    /// Safe: ⌘Z undoes our paste, then paste the raw transcript.
    case undoAndPasteRaw
    /// Do not touch the app. Put the raw transcript on the clipboard and say so.
    case copyRawOnly(BacktrackRefusal)
}

/// Backtrack sends an unconditional ⌘Z, which undoes whatever the frontmost app did last.
/// Before 2026-11-30 nothing checked that this was still our paste: switch apps or type a
/// word inside the 4 s window and Backtrack undid HIS work, then pasted raw text into
/// whatever was in front (adversarial review, 2026-11-30). The rule now: ⌘Z only when we
/// can show the same app, the same field, no selection, and our pasted text sitting
/// directly before the caret. Anything less degrades to copy-only.
public enum BacktrackGuard {

    public static func decide(
        requestID: UUID,
        target: BacktrackTarget?,
        now: BacktrackObservation
    ) -> BacktrackDecision {
        if now.secureInputActive { return .copyRawOnly(.secureInputActive) }
        guard let target else { return .copyRawOnly(.noRecordedPaste) }
        guard target.requestID == requestID else { return .copyRawOnly(.differentDictation) }
        guard now.frontmostBundleID == target.bundleID,
              now.frontmostProcessID == target.processID else {
            return .copyRawOnly(.applicationChanged)
        }
        switch now.sameFocusedElement {
        case .some(false): return .copyRawOnly(.focusChanged)
        case nil: return .copyRawOnly(.unverifiable)
        case .some(true): break
        }
        guard let selectionLength = now.selectionLength,
              let before = now.textBeforeCaret else {
            return .copyRawOnly(.unverifiable)
        }
        guard selectionLength == 0,
              normalized(before) == normalized(target.pastedText),
              !target.pastedText.isEmpty else {
            return .copyRawOnly(.fieldEdited)
        }
        return .undoAndPasteRaw
    }

    /// Sending Undo does not guarantee that the receiving app honored it.
    /// Require the caret and the document length to shrink by the same amount.
    public static func confirmUndo(
        target: BacktrackTarget, before: BacktrackObservation, after: BacktrackObservation
    ) -> BacktrackDecision {
        if after.secureInputActive { return .copyRawOnly(.secureInputActive) }
        guard after.frontmostBundleID == target.bundleID, after.frontmostProcessID == target.processID else {
            return .copyRawOnly(.applicationChanged)
        }
        guard after.sameFocusedElement == true else { return .copyRawOnly(.focusChanged) }
        guard let caret = before.caretOffset, let length = before.fieldLength,
              let newCaret = after.caretOffset, let newLength = after.fieldLength,
              let selection = after.selectionLength else { return .copyRawOnly(.unverifiable) }
        let removed = target.pastedText.utf16.count
        guard removed > 0, selection == 0, newCaret >= 0, newCaret <= newLength,
              caret - newCaret == removed, length - newLength == removed else {
            return .copyRawOnly(.fieldEdited)
        }
        return .undoAndPasteRaw
    }

    /// Whether this text ends at the cursor. Offsets are in UTF-16 units, as Accessibility reports them.
    public static func holds(_ text: String, before caret: Int, in field: String) -> Bool {
        let field = field as NSString, length = text.utf16.count
        guard length > 0, caret >= length, caret <= field.length else { return false }
        return normalized(field.substring(with: NSRange(location: caret - length, length: length))) == normalized(text)
    }

    /// Editors store line breaks their own way; only the text matters.
    static func normalized(_ s: String) -> String {
        s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }
}
