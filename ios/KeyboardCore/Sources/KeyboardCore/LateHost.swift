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

    /// `isOver`: the app has moved on from it, so showing it again would be a real change.
    private var past: [(document: KeyboardDocument, until: TimeInterval, isOver: Bool)] = []
    private var latest: KeyboardDocument?
    private var edits = 0
    private var unsureUntil = -TimeInterval.infinity

    /// Our own edit took the field from one text to the next. `start` and `edits` count the keyboard's edits before and after it.
    mutating func moved(from old: KeyboardDocument, to new: KeyboardDocument, start: Int, edits: Int,
                        now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        // After Return there is no latest text, and the older ones still count.
        if start != self.edits || latest.map({ $0.sameInsertionPoint(as: old) }) == false { leaveBehind(past.count) }
        past.removeAll { $0.until < now }
        past.append((old, now + Self.patience, false))
        latest = new
        self.edits = edits
    }

    /// This takes reports to arrive in order, so what the app showed before this text is over. After Backspace and
    /// the same letter again, the newest text is also an older one. Then the app may still be behind.
    mutating func saw(_ live: KeyboardDocument, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if let index = past.firstIndex(where: { !$0.isOver && $0.until >= now && $0.document.sameInsertionPoint(as: live) }) {
            leaveBehind(index)
        } else if latest?.sameInsertionPoint(as: live) == true {
            leaveBehind(past.count)
        }
    }

    private mutating func leaveBehind(_ count: Int) {
        for index in 0..<count { past[index].isOver = true }
    }

    /// The field once the app has caught up, when it shows one of our own earlier texts. Otherwise what it shows.
    /// This is enough to follow a word, but never to delete anything. That takes the exact text the app shows now.
    func expected(at live: KeyboardDocument, edits: Int,
                  now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> KeyboardDocument {
        guard edits == self.edits, let latest, !latest.sameInsertionPoint(as: live),
              past.contains(where: { !$0.isOver && $0.until >= now && $0.document.sameInsertionPoint(as: live) }) else { return live }
        return latest
    }

    /// Return was typed. The field can be empty, unchanged or another one now, so nothing is expected.
    /// The texts before it still count as old.
    mutating func returned(edits: Int, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if let latest { past.append((latest, now + Self.patience, false)) }
        latest = nil
        self.edits = edits
    }

    /// A letter was deleted that the app did not show yet, so for a while its text may be older than it seems.
    mutating func deletedUnseen(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        unsureUntil = now + Self.patience
    }

    /// Whether something may not be deleted now. For a second after our own edit, only the exact text it left is safe:
    /// a letter can have been typed over older text, and then the real one is not known. A word left as typed is no
    /// fault, a lost letter is.
    func isBehind(at live: KeyboardDocument, edits: Int,
                  now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        if now < unsureUntil { return true }
        let recent = past.filter { $0.until >= now }
        guard edits == self.edits, !recent.isEmpty else { return false }
        // After Return the newest text is not known, only the older ones.
        guard let latest else { return recent.contains { $0.document.sameInsertionPoint(as: live) } }
        return !latest.sameInsertionPoint(as: live)
    }
}
