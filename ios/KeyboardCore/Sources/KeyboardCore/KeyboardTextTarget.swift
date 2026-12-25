#if canImport(UIKit)
import UIKit

@MainActor
public protocol KeyboardTextTarget: AnyObject {
    func insertText(_ text: String)
    func deleteBackward()
    func moveCursor(by offset: Int)
    func advanceToNextInputMode()
    var needsGlobeKey: Bool { get }
    var textBeforeCursor: String? { get }
    var textAfterCursor: String? { get }
    var documentID: UUID? { get }
    var documentRevision: Int { get }
    /// How many edits and cursor moves the keyboard itself has made. The app's own changes do not count.
    var editCount: Int { get }
    var hasSelection: Bool { get }
    var selectedText: String? { get }
    var allowsSwipeTyping: Bool { get }
    var allowsQuickText: Bool { get }
    var allowsWordLearning: Bool { get }
    var allowsSpellingCorrections: Bool { get }
    var autocapitalization: TypingBehavior.Autocapitalization { get }
    var returnKeyLabel: String { get }
    func playClick()
    var canInsert: Bool { get }
}

extension KeyboardTextTarget {
    public var selectedText: String? { nil }
    public var allowsQuickText: Bool { allowsSwipeTyping }
    public var allowsWordLearning: Bool { allowsQuickText && allowsSpellingCorrections }

    /// The field as it is now, or nil when nothing can be typed into it.
    var document: KeyboardDocument? {
        guard canInsert, let id = documentID else { return nil }
        return KeyboardDocument(id: id, revision: documentRevision, before: textBeforeCursor,
                                after: textAfterCursor, hasSelection: hasSelection)
    }
}

/// Swiping is direct text entry. Host autocorrection preferences only govern
/// spelling guesses, not whether the user can draw a word.
public enum KeyboardField {
    /// During host teardown UIKit sometimes returns nil for the nonnull
    /// NSUUID property. Swift's direct UUID getter traps before it can be
    /// wrapped in Optional. Read the same public getter as a nullable object.
    @MainActor public static func liveDocumentID(_ proxy: any NSObjectProtocol) -> UUID? {
        let getter = #selector(getter: UITextDocumentProxy.documentIdentifier)
        guard proxy.responds(to: getter),
              let identifier = proxy.perform(getter)?.takeUnretainedValue() as? NSUUID else { return nil }
        return identifier as UUID
    }

    @MainActor public static func allowsSwipe(_ traits: any UITextInputTraits) -> Bool {
        guard traits.isSecureTextEntry != true else { return false }
        switch traits.keyboardType ?? .default {
        case .default, .asciiCapable, .twitter, .webSearch: return true
        default: return false
        }
    }
}
#endif
