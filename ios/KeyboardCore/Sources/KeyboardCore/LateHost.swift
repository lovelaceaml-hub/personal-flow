import Foundation

/// The app reports each of our edits on a later run loop, and a busy app only many letters later. Until then it
/// still shows the text as it stood before one of them. This is the one place that tells such an old report from a
/// real change, so that a word can be followed while the app catches up.
///
/// The keyboard counts every edit it makes. An edit that was not followed here makes the text uncertain, so then
/// nothing is expected.
struct LateHost {
    /// How long an app may still show the text from before an edit.
    static let patience: TimeInterval = 1
    /// How long it may show older text again after it has shown newer text.
    static let reordering = KeyboardEditReceipt.settling

    private var past: [(document: KeyboardDocument, leftAt: TimeInterval, until: TimeInterval)] = []
    private var latest: KeyboardDocument?
    private var edits = 0
    private var unsureUntil = -TimeInterval.infinity

    /// Our own edit took the field from one text to the next. `start` and `edits` count the keyboard's edits before and after it.
    mutating func moved(from old: KeyboardDocument, to new: KeyboardDocument, start: Int, edits: Int,
                        now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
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
}
