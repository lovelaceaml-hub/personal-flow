import Foundation

/// Applying a reviewed result requires the same focused element and selected text.
public enum TransformCommandPolicy {
    /// Up to this many characters Clean up replaces at once. The iPhone keyboard has the same limit.
    public static let seenAtAGlance = 160

    public static func canApply(secureInput: Bool, sameFocus: Bool,
                                original: String?, selected: String?) -> Bool {
        guard !secureInput, sameFocus, let original, let selected,
              !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return original == selected
    }
}
