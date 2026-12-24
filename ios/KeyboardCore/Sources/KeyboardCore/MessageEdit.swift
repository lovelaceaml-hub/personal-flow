import Foundation
import PersonalFlowContracts

/// Captured only when a user taps an editing action. No document content is saved.
struct MessageEdit {
    enum Scope { case selection, dictation, draft }
    static let previewLimit = 160
    static let maximumLength = 12_000
    /// What stands in the field now, and is replaced.
    let text: String
    /// The person's own words. A style starts from them and Undo brings them back, also after Clean up.
    let original: String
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
        return Self(text: text, original: text, document: document, scope: scope, prefix: prefix)
    }

    /// The text an edit has just put there, while it still stands untouched before the cursor or is selected.
    static func capture(after undo: Undo, document: KeyboardDocument, selected: String?, before: String?) -> Self? {
        guard undo.canRestore(document, selected: selected, before: before) else { return nil }
        let prefix = document.hasSelection ? document.before
            : String((before ?? "").dropLast(undo.replacement.count).suffix(24))
        return Self(text: undo.replacement, original: undo.original, document: document,
                    scope: document.hasSelection ? .selection : .dictation, prefix: prefix)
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
        return Undo(original: original, replacement: replacement, document: anchor)
    }
}

/// The styles in one row after Clean up.
enum StyleRow {
    /// The style used last comes first, the others keep the order of every other list.
    static func order(_ styles: [ToneProfile], last: String) -> [ToneProfile] {
        styles.filter { $0.id == last } + styles.filter { $0.id != last }
    }

    /// The row appears where the wand was. A second tap on the wand must not choose a style, which would send the text.
    static let settling: TimeInterval = 0.6

    static func takesTaps(shownAt: TimeInterval, now: TimeInterval) -> Bool { now - shownAt >= settling }
}
