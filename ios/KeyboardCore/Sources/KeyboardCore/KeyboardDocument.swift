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

    func matches(_ current: KeyboardDocument, requiringRevision: Bool = false) -> Bool {
        id == current.id && before == current.before && after == current.after
            && !hasSelection && !current.hasSelection
            && (!requiringRevision || revision == current.revision)
    }

    func afterInserting(_ text: String) -> KeyboardDocument {
        KeyboardDocument(id: id, revision: revision, before: before + text, after: after, hasSelection: false)
    }
}
