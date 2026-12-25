import Foundation

/// The app reports each of our edits on a later run loop, and a busy app only many letters later. Until then it
/// still shows the text as it stood before one of them. This is the one place that tells such an old report from a
/// real change, so that a word can be followed while the app catches up.
struct LateHost {
    /// How long an app may still show the text from before an edit.
    static let patience: TimeInterval = 1

    private var past: [(document: KeyboardDocument, leftAt: TimeInterval)] = []
    private var latest: KeyboardDocument?

    /// Our own edit took the field from one text to the next.
    mutating func moved(from old: KeyboardDocument, to new: KeyboardDocument,
                        now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if latest?.sameInsertionPoint(as: old) != true { past = [] }
        past.removeAll { now - $0.leftAt > Self.patience }
        past.append((old, now))
        latest = new
    }

    /// The field once the app has caught up, when it shows one of our own earlier texts. Otherwise what it shows.
    /// This is enough to follow a word, but never to delete anything. That takes the exact text the app shows now.
    func expected(at live: KeyboardDocument,
                  now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> KeyboardDocument {
        guard let latest, !latest.sameInsertionPoint(as: live),
              past.contains(where: { now - $0.leftAt <= Self.patience && $0.document.sameInsertionPoint(as: live) })
        else { return live }
        return latest
    }
}

/// Words that were finished before the app showed them. They are corrected once it shows exactly what was typed.
struct LateWords {
    private struct Word {
        let token: TypedToken
        let boundary: String
        /// Where the word starts in `text`.
        let start: Int
        var end: Int { start + token.literal.count + boundary.count }
    }

    struct Edit: Equatable {
        let old: String
        let new: String
    }

    private var words: [Word] = []
    /// Everything typed from the first of these words on.
    private var text = ""
    private(set) var document: KeyboardDocument {
        didSet { shownSince = nil }
    }
    private var shownSince: TimeInterval?

    /// An app that changes a word itself does so right after it gets it, and reports that a moment later.
    static let settling: TimeInterval = 0.05

    init(at document: KeyboardDocument) { self.document = document }

    var isEmpty: Bool { words.isEmpty }

    /// True once the app has shown exactly this text for a moment, with nothing else after it.
    mutating func isSettled(at live: KeyboardDocument, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard document.sameInsertionPoint(as: live) else { shownSince = nil; return false }
        let since = shownSince ?? now
        shownSince = since
        return now - since >= Self.settling
    }

    /// The word is complete. Its boundary is about to be typed.
    mutating func finish(_ token: TypedToken, boundary: String) {
        if words.isEmpty || !document.sameInsertionPoint(as: token.document) || !text.hasSuffix(token.literal) {
            words = []
            text = token.literal
            document = token.document
        }
        words.append(Word(token: token, boundary: boundary, start: text.count - token.literal.count))
    }

    /// Any edit that does not continue this text ends the wait.
    mutating func typed(_ addition: String, from old: KeyboardDocument, to new: KeyboardDocument) {
        guard document.sameInsertionPoint(as: old) else { words = []; return }
        text += addition
        document = new
    }

    /// A word whose boundary is deleted is being edited, so it is left alone.
    mutating func deletedLast(from old: KeyboardDocument, to new: KeyboardDocument) {
        guard document.sameInsertionPoint(as: old), !text.isEmpty else { words = []; return }
        text.removeLast()
        document = new
        words.removeAll { $0.end > text.count }
    }

    /// The smallest edit that corrects these words, or nil when nothing changes or `before` is not exactly what was typed.
    /// `fix` gets each word with the text up to and including it, and returns that text corrected.
    func edit(before: String, fix: (_ token: TypedToken, _ before: String, _ boundary: String) -> String?) -> Edit? {
        guard !words.isEmpty, before.hasSuffix(text) else { return nil }
        let typed = Array(text)
        var fixed = String(before.dropLast(typed.count)), done = 0
        for word in words {
            let end = word.start + word.token.literal.count
            fixed += String(typed[done..<end])
            fixed = fix(word.token, fixed, word.boundary) ?? fixed
            done = end
        }
        fixed += String(typed[done...])
        guard fixed != before else { return nil }
        let same = zip(before, fixed).prefix { $0 == $1 }.count
        return Edit(old: String(before.dropFirst(same)), new: String(fixed.dropFirst(same)))
    }
}
