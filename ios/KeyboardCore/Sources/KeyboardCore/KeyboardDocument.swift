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

    /// The one test for whether text we typed or read is still where we left it. The host
    /// raises the revision for our own edits as well as the user's, so only the field and the
    /// text around the cursor count. Anything that deletes also checks its exact live suffix.
    func sameInsertionPoint(as current: KeyboardDocument) -> Bool {
        samePlace(as: current) && !hasSelection
    }

    /// Also true for an unchanged selection, which a dictation may replace.
    func samePlace(as current: KeyboardDocument) -> Bool {
        id == current.id && before == current.before && after == current.after
            && hasSelection == current.hasSelection
    }

    func afterInserting(_ text: String, revision: Int) -> KeyboardDocument {
        KeyboardDocument(id: id, revision: revision, before: before + text, after: after, hasSelection: false)
    }
}

/// Where a dictation belongs. Once the cursor has been seen anywhere else, similar text is not
/// proof that it came back, so the words wait for a tap on Insert.
struct DictationPlace {
    private var document: KeyboardDocument?

    init(_ document: KeyboardDocument? = nil) { self.document = document }

    mutating func hostChanged(to current: KeyboardDocument?) {
        if let document, let current, !document.samePlace(as: current) { self.document = nil }
    }

    func isUnchanged(at current: KeyboardDocument?) -> Bool {
        guard let document, let current else { return false }
        return document.samePlace(as: current)
    }
}

/// Only adjacent, unchanged literal taps may authorize a sentence repair.
/// Pasting the same words into a new field never carries this evidence over.
struct TypedContext {
    let words: [String]
    let document: KeyboardDocument
    let proposedSplit: String?

    init?(token: TypedToken, at current: KeyboardDocument, before: String?, revision: Int,
          proposedSplit: String? = nil) {
        guard token.matches(current, beforeCursor: before), token.literal.count <= 16,
              token.literal.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" }) else { return nil }
        self.proposedSplit = proposedSplit
        words = Array((token.preceding + [token.literal]).suffix(2))
        document = current.afterInserting(" ", revision: revision)
    }
}

/// A word produced only by taps in this field. Host revisions can change
/// independently of the text and selection. Never use an earlier projection
/// to authorize deletion. Only an exact live suffix and caret can do that.
struct TypedToken {
    let literal: String
    let document: KeyboardDocument
    let preceding: [String]
    let previousSplit: String?
    let evidence: [TapCalibration.Evidence]
    let automaticInitial: Bool
    private let prior: KeyboardDocument?
    private let older: KeyboardDocument?
    private let recordedAt: TimeInterval

    func isCurrentOrPending(_ live: KeyboardDocument,
                            now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        if document.sameInsertionPoint(as: live) { return true }
        // A callback can expose one of the last two pre-insertion states.
        return now >= recordedAt && now - recordedAt <= 0.12 &&
            live.revision >= document.revision && live.revision - document.revision <= 2 &&
            (prior?.sameInsertionPoint(as: live) == true || older?.sameInsertionPoint(as: live) == true)
    }

    static func recording(_ character: String, before: KeyboardDocument,
                          revision: Int, previous: TypedToken?,
                          context: TypedContext? = nil, evidence: TapCalibration.Evidence? = nil,
                          automaticShift: Bool = false,
                          now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> TypedToken? {
        guard character.count == 1, let key = character.first, !before.hasSelection else { return nil }
        let apostrophe = key == "'" || key == "’"
        guard key.isLetter || key.isNumber || apostrophe else { return nil }
        let start: KeyboardDocument
        let literal: String
        let preceding: [String]
        var previousSplit: String?
        var automaticInitial = automaticShift && key.isUppercase
        var pendingPrior = before
        var pendingOlder: KeyboardDocument?
        var pendingSince = now
        var samples = [TapCalibration.Evidence]()
        if let previous, previous.isCurrentOrPending(before, now: now), previous.literal.count < 80 {
            // Keep at most two outstanding insertions. A lagging proxy must
            // never renew the deadline for the first unresolved tap.
            if !previous.document.sameInsertionPoint(as: before) {
                guard previous.prior?.sameInsertionPoint(as: before) == true else { return nil }
                pendingPrior = previous.document
                pendingOlder = previous.prior
                pendingSince = previous.recordedAt
            }
            automaticInitial = previous.automaticInitial
            start = previous.document
            literal = previous.literal + character
            preceding = previous.preceding
            previousSplit = previous.previousSplit
            samples = previous.evidence
        } else if !apostrophe, Self.wordMayStart(after: before.before) {
            start = before
            literal = character
            if let context, context.document.sameInsertionPoint(as: before) {
                preceding = context.words
                previousSplit = context.proposedSplit
            } else {
                preceding = []
            }
        } else { return nil }
        if let evidence, character.lowercased() == evidence.letter, literal.count <= 24 {
            samples.append(evidence)
        }
        return TypedToken(literal: literal, document: start.afterInserting(character, revision: revision),
                          preceding: preceding, previousSplit: previousSplit,
                          evidence: samples, automaticInitial: automaticInitial,
                          prior: pendingPrior, older: pendingOlder, recordedAt: pendingSince)
    }

    /// Where Apple's keyboard also corrects the next word. Not after a hyphen, a slash, a colon, one period, a digit
    /// or # @ *, which are common in codes, addresses and tags.
    static func wordMayStart(after text: String) -> Bool {
        guard let last = text.last else { return true }
        return last.isWhitespace || "([{\"“—–…,".contains(last) || text.hasSuffix("...")
            || last.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }
    }

    func removingLast(at current: KeyboardDocument, result: KeyboardDocument) -> TypedToken? {
        guard literal.count > 1, document.sameInsertionPoint(as: current),
              current.id == result.id, !result.hasSelection, current.after == result.after,
              result.before.hasSuffix(current.before.dropLast()),
              result.before.hasSuffix(literal.dropLast().suffix(24)) else { return nil }
        return TypedToken(literal: String(literal.dropLast()), document: result,
                          preceding: preceding, previousSplit: nil,
                          evidence: [], automaticInitial: automaticInitial,
                          prior: nil, older: nil,
                          recordedAt: ProcessInfo.processInfo.systemUptime)
    }

    func matches(_ current: KeyboardDocument, beforeCursor: String?) -> Bool {
        document.sameInsertionPoint(as: current) && beforeCursor?.hasSuffix(literal) == true
    }
}
