import Foundation

/// A bounded pair of consecutive swipes. Keep the token text separate from
/// its inserted whitespace so a previous correction preserves the newer word.
struct SwipeResult {
    private struct Token {
        var original: KeyboardDocument
        let alternatives: [String]
        var word: String?
        var insertion = ""
        var evidence: SwipeEvidence?
        var automaticCandidates = [SwipeDecoder.Candidate]()

        var choices: [String] { alternatives.filter { $0 != word } }

        mutating func select(_ newWord: String) {
            word = newWord
            insertion = TypingBehavior.smartInsertionText(newWord, before: original.before,
                                                         after: original.after)
        }
    }

    struct Edit {
        let remove: String
        let insert: String
        let replacing: String?
    }

    private var latest: Token
    private var previous: Token?
    private(set) var document: KeyboardDocument
    private(set) var reviewingPrevious = false
    private var dismissed = false
    private var awaitingAcknowledgement = false
    private(set) var awaitingHost = false
    var missed = false

    var original: KeyboardDocument { latest.original }
    var insertion: String { latest.insertion }
    var expectsSpace: Bool { insertion.last?.isLetter == true }
    /// Only automatic, untouched words are eligible for look-back. The two
    /// visible alternatives are still available after either kind of edit.
    mutating func allowContextReview(_ candidates: [SwipeDecoder.Candidate]) {
        latest.automaticCandidates = candidates
    }

    mutating func lockChoices() {
        latest.automaticCandidates = []
        previous?.automaticCandidates = []
    }

    /// Plan the previous-word fix and the new insertion as one suffix edit.
    /// The Undo target is the original word *followed by* the new swipe.
    mutating func contextualEdit(at current: KeyboardDocument, beforeCursor: String?,
                                 protected: Set<String>) -> (edit: Edit, undo: CorrectionUndo)? {
        guard let previous, !previous.insertion.isEmpty, let next = latest.word,
              current.matches(latest.original), current.after.first?.isWhitespace ?? true,
              let beforeCursor, beforeCursor.hasSuffix(previous.insertion),
              let alternative = SwipeContext.previousChoice(previous.automaticCandidates,
                   before: previous.original.before, next: next, protected: protected),
              let chosen = previous.choices.first(where: { $0.lowercased() == alternative }) else { return nil }
        var projected = self
        projected.didInsert(revision: current.revision)
        var corrected = projected
        corrected.switchWord()
        guard let edit = corrected.select(chosen, at: projected.document,
                                          beforeCursor: beforeCursor + latest.insertion) else { return nil }
        projected.previous?.evidence = nil
        projected.previous?.automaticCandidates = []
        self = corrected
        let undo = CorrectionUndo(receipt: KeyboardEditReceipt(current), remove: edit.insert,
                                  restore: edit.remove, previous: projected)
        return (Edit(remove: previous.insertion, insert: edit.insert, replacing: previous.word), undo)
    }

    var selectedEvidence: SwipeEvidence? { reviewingPrevious ? previous?.evidence : latest.evidence }
    var latestEvidence: SwipeEvidence? {
        get { latest.evidence }
        set { latest.evidence = newValue }
    }
    var previousEvidence: SwipeEvidence? { previous?.evidence }
    mutating func dropEvidence() {
        previous?.evidence = nil
        latest.evidence = nil
    }

    var previousWord: String? { previous?.word }
    var choices: [String] { reviewingPrevious ? previous?.choices ?? [] : latest.choices }
    var showsChoices: Bool { !dismissed && (!choices.isEmpty || previousWord != nil) }

    init(document: KeyboardDocument, choices: [String], preceding: SwipeResult? = nil,
         beforeCursor: String? = nil, missed: Bool = false) {
        self.document = document
        self.latest = Token(original: document, alternatives: choices)
        self.missed = missed
        if let last = preceding, last.document.matches(document), last.expectsSpace,
           !last.latest.choices.isEmpty, beforeCursor?.hasSuffix(last.insertion) == true {
            previous = last.latest
        }
    }

    mutating func switchWord() {
        guard previous != nil, !dismissed, !insertion.isEmpty else { return }
        reviewingPrevious.toggle()
    }

    mutating func dismissChoices() {
        reviewingPrevious = false
        dismissed = true
        lockChoices()
        missed = false
    }

    /// Plan the exact suffix edit before making any calls to the text proxy.
    /// No cursor movement, approximate string matching, or partial deletion.
    mutating func select(_ word: String, at current: KeyboardDocument, beforeCursor: String?) -> Edit? {
        guard !dismissed, document.matches(current), choices.contains(word) else { return nil }
        let suffix: String
        let replacement: String
        let priorChoice: String?
        if reviewingPrevious {
            guard var older = previous, !latest.insertion.isEmpty else { return nil }
            suffix = older.insertion + latest.insertion
            guard beforeCursor?.hasSuffix(suffix) == true else { return nil }
            priorChoice = older.word
            older.evidence = nil
            older.automaticCandidates = []
            older.select(word)
            previous = older
            latest.original = older.original.afterInserting(older.insertion, revision: current.revision)
            replacement = older.insertion + latest.insertion
        } else {
            suffix = latest.insertion
            guard suffix.isEmpty || beforeCursor?.hasSuffix(suffix) == true else { return nil }
            priorChoice = latest.word
            latest.evidence = nil
            latest.automaticCandidates = []
            latest.select(word)
            replacement = latest.insertion
        }
        reviewingPrevious = false
        missed = false
        return Edit(remove: suffix, insert: replacement, replacing: priorChoice)
    }

    mutating func holdForHost() {
        guard insertion.isEmpty else { return }
        awaitingHost = true
        awaitingAcknowledgement = true
    }

    mutating func didInsert(revision: Int) {
        awaitingHost = false
        document = latest.original.afterInserting(latest.insertion, revision: revision)
        awaitingAcknowledgement = true
    }

    /// UIKit can report our own insertion on the following run loop. Admit one
    /// text callback only, never a selection change or a series of host edits.
    mutating func acknowledgeInsertion(at current: KeyboardDocument, textRevision: Int?) -> Bool {
        guard awaitingAcknowledgement, awaitingHost || !insertion.isEmpty,
              textRevision == current.revision, current.revision == document.revision &+ 1,
              document.sameInsertionPoint(as: current),
              awaitingHost || current.before.hasSuffix(insertion) else { return false }
        awaitingAcknowledgement = false
        awaitingHost = false
        document = current
        return true
    }

    func waitingForInsertion(_ expected: KeyboardDocument, at current: KeyboardDocument) -> Bool {
        awaitingAcknowledgement && !insertion.isEmpty && document == expected
            && current.revision == expected.revision && original.sameInsertionPoint(as: current)
            && !expected.sameInsertionPoint(as: current)
    }
}
