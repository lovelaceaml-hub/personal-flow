import Foundation

/// The text one of our own edits left behind. The host reports that edit on a later run loop,
/// sometimes once for the text and again for the selection, so revisions say nothing about
/// whether it still stands. The field and the text on both sides of the cursor do.
struct KeyboardEditReceipt {
    /// How long the host may still be applying our edit when it calls back.
    static let settling: TimeInterval = 0.12

    let document: KeyboardDocument
    private let madeAt: TimeInterval

    init(_ document: KeyboardDocument, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        self.document = document
        madeAt = time
    }

    /// Required before acting on the edit. Deleting also needs its exact text before the cursor.
    func isCurrent(at live: KeyboardDocument) -> Bool { document.sameInsertionPoint(as: live) }

    fileprivate func survives(_ live: KeyboardDocument, now: TimeInterval) -> Bool {
        isCurrent(at: live) || (live.id == document.id && !live.hasSelection && isSettling(now: now))
    }

    fileprivate func isSettling(now: TimeInterval) -> Bool { now >= madeAt && now - madeAt <= Self.settling }
}

/// Every edit a later key can still adjust or take back. One owner and one rule: an edit
/// stands while its own text is still around the cursor, and is dropped at the first callback
/// that shows anything else.
struct PendingEdits {
    struct Replacement {
        let original: String
        let replacement: String
        let receipt: KeyboardEditReceipt
    }

    /// The last typed space. A second one ends the sentence, and punctuation closes it up.
    var space: (at: TimeInterval, receipt: KeyboardEditReceipt)?
    /// The space a suggestion brought with it.
    var suggestedSpace: KeyboardEditReceipt? { didSet { suggestedSpacePressed = false } }
    /// Space was pressed over that one. Punctuation still closes it up, but another press counts.
    private var suggestedSpacePressed = false
    /// An emoji that needs a space before the next word.
    var emoji: KeyboardEditReceipt?
    var punctuation: KeyboardEditReceipt?
    var listMarker: KeyboardEditReceipt?
    /// A snippet trigger typed so far, starting at its semicolon.
    var snippet: (literal: String, receipt: KeyboardEditReceipt)?
    var correction: CorrectionUndo?
    /// Quick Text or a snippet that replaced its trigger.
    var replacement: Replacement?
    var dictation: KeyboardEditReceipt?
    /// The field before and after the latest key, for reading a host that lags behind it.
    var key: (prior: KeyboardDocument, receipt: KeyboardEditReceipt)?

    mutating func reconcile(at live: KeyboardDocument?, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let live else { self = Self(); return }
        func ended(_ receipt: KeyboardEditReceipt?) -> Bool { receipt?.survives(live, now: now) == false }
        if ended(space?.receipt) { space = nil }
        if ended(suggestedSpace) { suggestedSpace = nil }
        if ended(emoji) { emoji = nil }
        if ended(punctuation) { punctuation = nil }
        if ended(listMarker) { listMarker = nil }
        if ended(snippet?.receipt) { snippet = nil }
        if ended(correction?.receipt) { correction = nil }
        if ended(replacement?.receipt) { replacement = nil }
        if ended(dictation) { dictation = nil }
        if ended(key?.receipt) { key = nil }
    }

    /// Spacing and punctuation that only the very next key may adjust.
    mutating func clearSpacing() {
        space = nil
        suggestedSpace = nil
        emoji = nil
        punctuation = nil
        listMarker = nil
    }

    /// True when the space before the cursor is one a suggestion added.
    mutating func takeSuggestedSpace(at live: KeyboardDocument?) -> Bool {
        defer { suggestedSpace = nil }
        guard let live, let suggestedSpace else { return false }
        return suggestedSpace.isCurrent(at: live) && live.before.last == " "
    }

    /// True for the first Space press after a suggestion, whose space is already there.
    mutating func absorbSpace(at live: KeyboardDocument?) -> Bool {
        let receipt = suggestedSpace, pressed = suggestedSpacePressed
        guard takeSuggestedSpace(at: live), !pressed else { return false }
        suggestedSpace = receipt
        suggestedSpacePressed = true
        return true
    }

    /// The text before the cursor once a lagging host catches up with the latest key.
    func textBefore(at live: KeyboardDocument, full: String?,
                    now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> String? {
        guard let key, key.receipt.isSettling(now: now), key.prior.sameInsertionPoint(as: live) else { return full }
        return key.receipt.document.before
    }
}

/// Shift for the next letter. Automatic capitals follow the text. A choice made by hand
/// holds until something is typed or the cursor moves.
struct ShiftKey {
    private(set) var state = ShiftState.oneShot
    private(set) var isAutomatic = true
    private var turnedOffAt: KeyboardDocument?
    private var lastTap = -TimeInterval.infinity

    mutating func tap(at live: KeyboardDocument?, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        state.tapped(withinDoubleTapWindow: now - lastTap < 0.35)
        lastTap = now
        isAutomatic = false
        turnedOffAt = state == .off ? live : nil
    }

    mutating func consumedByCharacter() {
        state.consumedByCharacter()
        turnedOffAt = nil
    }

    mutating func follow(capitalize: Bool, at live: KeyboardDocument?) {
        if state == .locked || (state == .oneShot && !isAutomatic) { return }
        if let live, turnedOffAt?.sameInsertionPoint(as: live) == true { return }
        turnedOffAt = nil
        state = capitalize ? .oneShot : .off
        isAutomatic = capitalize
    }
}
