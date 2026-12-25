import Foundation

/// Applying a reviewed result requires the same focused element and selected text.
public enum TransformCommandPolicy {
    /// Up to this many characters Clean up replaces at once. The iPhone keyboard has the same limit.
    public static let seenAtAGlance = 160

    public enum Opening: Equatable, Sendable { case open, stayQuiet, askForSelection }

    /// Whether the wand opens over another app. A stray tap says nothing. The menu and the shortcut say what is missing.
    public static func opening(byTap: Bool, isBusy: Bool, secureInput: Bool, isPasswordApp: Bool, selected: String?) -> Opening {
        guard !isBusy else { return .stayQuiet }
        guard !secureInput, !isPasswordApp, let selected,
              !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return byTap ? .stayQuiet : .askForSelection }
        return .open
    }

    /// Text on a page that cannot be edited is only offered to copy. Nil is an app that does not say.
    public static func isEditable(textCanBeSet: Bool?, valueCanBeSet: Bool?) -> Bool {
        textCanBeSet == true || valueCanBeSet == true || (textCanBeSet == nil && valueCanBeSet == nil)
    }

    /// The same words elsewhere in a text are another selection. An app that never named the place is not held to it.
    public static func isSamePlace(_ then: NSRange?, _ now: NSRange?) -> Bool { then == nil || then == now }

    public static func canApply(secureInput: Bool, sameFocus: Bool,
                                original: String?, selected: String?) -> Bool {
        guard !secureInput, sameFocus, let original, let selected,
              !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return original == selected
    }
}
