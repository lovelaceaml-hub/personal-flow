import Foundation

/// A snippet while it is being edited, with the version the edit began from. A star tapped in the list, or an
/// edit from another device, can change the saved one meanwhile.
public struct SnippetDraft: Equatable, Sendable {
    public let original: SnippetEntry
    public var edited: SnippetEntry
    /// Not in the library yet.
    public let isNew: Bool

    public init(_ entry: SnippetEntry, isNew: Bool = false) {
        original = entry
        edited = entry
        self.isNew = isNew
    }

    public var isChanged: Bool { !Self.isSame(original, edited) }

    /// This edit on top of what is saved now, or `nil` when the person has to choose: both changed the same
    /// part, or the snippet was deleted meanwhile.
    public func merged(onto saved: SnippetEntry?) -> SnippetEntry? {
        guard let saved else { return isNew ? edited : nil }
        let result = combined(with: saved)
        return result.isClash ? nil : result.entry
    }

    /// The same, with this edit winning wherever both changed something.
    public func overriding(_ saved: SnippetEntry?) -> SnippetEntry {
        saved.map { combined(with: $0).entry } ?? edited
    }

    private func combined(with saved: SnippetEntry) -> (entry: SnippetEntry, isClash: Bool) {
        var entry = saved
        var isClash = false
        func take<Value: Equatable>(_ key: WritableKeyPath<SnippetEntry, Value>) {
            let mine = edited[keyPath: key], before = original[keyPath: key], now = saved[keyPath: key]
            guard mine != before else { return }
            if now != before, now != mine { isClash = true }
            entry[keyPath: key] = mine
        }
        take(\.trigger)
        take(\.expansion)
        take(\.starred)
        take(\.sensitive)
        take(\.templatesEnabled)
        take(\.quickText)
        return (entry, isClash)
    }

    private static func isSame(_ one: SnippetEntry, _ other: SnippetEntry) -> Bool {
        one.trigger == other.trigger && one.expansion == other.expansion && one.starred == other.starred
            && one.sensitive == other.sensitive && one.templatesEnabled == other.templatesEnabled && one.quickText == other.quickText
    }
}
