import Foundation

/// The app reports each of our edits on a later run loop, and a busy app only many letters later. Until then it
/// still shows the text as it stood before one of them. This is the one place that tells such an old report from a
/// real change, so that a word can be followed while the app catches up.
///
/// The keyboard counts every edit it makes. An edit that was not followed here makes the text uncertain, so then
/// nothing is expected and no word may wait.
struct LateHost {
    /// How long an app may still show the text from before an edit.
    static let patience: TimeInterval = 1
    /// How long it may show older text again after it has shown newer text.
    static let reordering = KeyboardEditReceipt.settling

    private var past: [(document: KeyboardDocument, leftAt: TimeInterval, until: TimeInterval)] = []
    private var latest: KeyboardDocument?
    private var edits = 0
    private var lostTrackAt = -TimeInterval.infinity
    private var unsureUntil = -TimeInterval.infinity

    /// Our own edit took the field from one text to the next. `start` and `edits` count the keyboard's edits before and after it.
    mutating func moved(from old: KeyboardDocument, to new: KeyboardDocument, start: Int, edits: Int,
                        now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if latest != nil, start != self.edits { lostTrackAt = now }
        // After Return there is no latest text, and the older ones still count.
        if start != self.edits || latest.map({ $0.sameInsertionPoint(as: old) }) == false { past = [] }
        past.removeAll { $0.until < now }
        past.append((old, now, now + Self.patience))
        latest = new
        self.edits = edits
    }

    /// Reports arrive in order, so what the app showed before this text is over.
    mutating func saw(_ live: KeyboardDocument, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let end: Int
        if latest?.sameInsertionPoint(as: live) == true {
            end = past.count
        } else if let index = past.firstIndex(where: { $0.until >= now && $0.document.sameInsertionPoint(as: live) }) {
            end = index
        } else { return }
        for index in 0..<end { past[index].until = min(past[index].until, past[index].leftAt + Self.reordering) }
    }

    /// The field once the app has caught up, when it shows one of our own earlier texts. Otherwise what it shows.
    /// This is enough to follow a word, but never to delete anything. That takes the exact text the app shows now.
    func expected(at live: KeyboardDocument, edits: Int,
                  now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> KeyboardDocument {
        isOld(live, edits: edits, now: now) ? latest ?? live : live
    }

    private func isOld(_ live: KeyboardDocument, edits: Int, now: TimeInterval) -> Bool {
        edits == self.edits && latest?.sameInsertionPoint(as: live) != true
            && past.contains { $0.until >= now && $0.document.sameInsertionPoint(as: live) }
    }

    /// Return was typed. The field can be empty, unchanged or another one now, so nothing is expected.
    /// The texts before it still count as old.
    mutating func returned(edits: Int, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if let latest { past.append((latest, now, now + Self.patience)) }
        latest = nil
        self.edits = edits
    }

    /// A letter was deleted that the app did not show yet, so for a while its text may be older than it seems.
    mutating func deletedUnseen(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        unsureUntil = now + Self.patience
    }

    /// Whether the app may still show a text from before one of our edits. Nothing may be deleted then.
    func isBehind(at live: KeyboardDocument, edits: Int,
                  now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        now < unsureUntil || isOld(live, edits: edits, now: now)
    }

    /// Whether this is the text after every edit the keyboard made.
    func isLatest(_ document: KeyboardDocument, edits: Int,
                  now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        edits == self.edits && latest?.sameInsertionPoint(as: document) == true && now - lostTrackAt > Self.patience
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
    private var editedAt: TimeInterval = 0
    private var shownSince: TimeInterval?

    /// An app that changes a word itself does so right after it gets it, and reports that a moment later.
    static let settling: TimeInterval = 0.05
    /// With an even later app, the person can have moved the cursor before we hear of it. Then the word stays as typed.
    static let longestDelay: TimeInterval = 0.3

    init(at document: KeyboardDocument) { self.document = document }

    var isEmpty: Bool { words.isEmpty }

    /// True once the app has shown exactly this text for a moment, with nothing else after it.
    mutating func isSettled(at live: KeyboardDocument, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard document.sameInsertionPoint(as: live) else { shownSince = nil; return false }
        if shownSince == nil, now - editedAt > Self.longestDelay { words = [] }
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
    mutating func typed(_ addition: String, from old: KeyboardDocument, to new: KeyboardDocument,
                        now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard document.sameInsertionPoint(as: old) else { words = []; return }
        text += addition
        document = new
        editedAt = now
    }

    /// A word whose boundary is deleted is being edited, so it is left alone.
    mutating func deletedLast(from old: KeyboardDocument, to new: KeyboardDocument,
                              now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard document.sameInsertionPoint(as: old), !text.isEmpty else { words = []; return }
        text.removeLast()
        document = new
        editedAt = now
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
