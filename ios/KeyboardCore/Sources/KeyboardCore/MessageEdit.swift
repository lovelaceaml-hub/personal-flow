import Foundation

/// Captured only when a user taps an editing action. No document content is saved.
struct MessageEdit {
    enum Scope { case selection, dictation, draft }
    static let previewLimit = 160
    static let maximumLength = 12_000
    let text: String
    let document: KeyboardDocument
    let scope: Scope
    private let prefix: String

    /// The proxy may supply only the end of a long draft. Never splice a long
    /// draft with repeated deletes. Require an explicit selection instead.
    static func capture(document: KeyboardDocument, selected: String?, before: String?,
                        lastDictation: (text: String, document: KeyboardDocument)? = nil) -> Self? {
        let text: String
        let scope: Scope
        if document.hasSelection {
            guard let selected else { return nil }
            text = selected
            scope = .selection
        } else if let lastDictation, lastDictation.document.sameInsertionPoint(as: document) {
            guard before?.hasSuffix(lastDictation.text) == true else { return nil }
            text = lastDictation.text
            scope = .dictation
        } else {
            guard document.after.isEmpty, let before, !before.isEmpty else { return nil }
            text = before
            scope = .draft
        }
        guard text.utf16.count <= maximumLength,
              text.contains(where: { !$0.isWhitespace }) else { return nil }
        let prefix: String
        if scope == .selection { prefix = document.before }
        else { prefix = String((before ?? "").dropLast(text.count).suffix(24)) }
        return Self(text: text, document: document, scope: scope, prefix: prefix)
    }

    var needsSelection: Bool { scope != .selection && text.utf16.count > Self.previewLimit }

    func requiresPreview(for result: String) -> Bool {
        max(text.utf16.count, result.utf16.count) > Self.previewLimit
    }

    func matches(_ current: KeyboardDocument, selected: String?, before: String?) -> Bool {
        guard current.id == document.id, current.before == document.before,
              current.after == document.after, current.hasSelection == document.hasSelection else { return false }
        switch scope {
        case .selection: return selected == text
        case .dictation: return before?.hasSuffix(text) == true
        case .draft: return before == text
        }
    }

    struct Undo {
        let original: String
        let replacement: String
        let document: KeyboardDocument

        func canRestore(_ current: KeyboardDocument, selected: String?, before: String?) -> Bool {
            guard !replacement.isEmpty, current.id == document.id,
                  current.after == document.after else { return false }
            if current.hasSelection {
                return selected == replacement && current.before == document.before
            }
            guard replacement.utf16.count <= MessageEdit.previewLimit else { return false }
            return document.afterInserting(replacement, revision: current.revision).sameInsertionPoint(as: current)
                && before?.hasSuffix(replacement) == true
        }
    }

    func undo(for replacement: String) -> Undo {
        let anchor = KeyboardDocument(id: document.id, revision: document.revision, before: prefix,
                                      after: document.after, hasSelection: false)
        return Undo(original: text, replacement: replacement, document: anchor)
    }
}
