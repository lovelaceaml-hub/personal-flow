import Foundation

/// The cursor context used to validate deferred keyboard edits.
struct KeyboardDocument: Equatable {
    private static let contextLimit = 24

    let id: UUID
    let revision: Int
    let before: String
    let after: String
    let hasSelection: Bool

    init(id: UUID, revision: Int, before: String?, after: String?, hasSelection: Bool) {
        self.id = id
        self.revision = revision
        self.before = String((before ?? "").suffix(Self.contextLimit))
        self.after = String((after ?? "").prefix(Self.contextLimit))
        self.hasSelection = hasSelection
    }

    func matches(_ current: KeyboardDocument) -> Bool {
        revision == current.revision && sameInsertionPoint(as: current)
    }

    func matchesSelection(_ current: KeyboardDocument, expected: String, selected: String?) -> Bool {
        hasSelection && self == current && !expected.isEmpty && selected == expected
    }

    func matchesReplacement(_ current: KeyboardDocument, expected: String, beforeCursor: String?) -> Bool {
        !expected.isEmpty && matches(current) && beforeCursor?.hasSuffix(expected) == true
    }

    /// A live swipe, like a tap, only inserts. A host refresh can change the
    /// revision between touch-down and lift without changing the cursor context.
    /// Deferred actions and replacements must still use matches(_:).
    func sameInsertionPoint(as current: KeyboardDocument) -> Bool {
        id == current.id && before == current.before && after == current.after
            && !hasSelection && !current.hasSelection
    }

    func afterInserting(_ text: String, revision: Int) -> KeyboardDocument {
        KeyboardDocument(id: id, revision: revision, before: before + text, after: after, hasSelection: false)
    }
}
