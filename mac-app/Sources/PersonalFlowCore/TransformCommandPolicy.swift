import Foundation

/// Applying a reviewed result requires the same focused element and selected text.
public enum TransformCommandPolicy {
    public static func canApply(secureInput: Bool, sameFocus: Bool,
                                original: String?, selected: String?) -> Bool {
        guard !secureInput, sameFocus, let original, let selected,
              !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return original == selected
    }
}
