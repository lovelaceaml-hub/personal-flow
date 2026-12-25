import AppKit
import ApplicationServices
import Carbon.HIToolbox
import PersonalFlowContracts
import PersonalFlowCore

/// The AppKit half of the paste. All the judgement lives in `ClipboardRestorePolicy`
/// (pure, unit-tested); this file only does what it is told to the real pasteboard.
@MainActor
final class Paster {

    /// The clipboard we still owe Anthony back, and the change count we left behind when we
    /// wrote our own text. Held between `deliver` and the delayed `restore`.
    private var pendingSaved: PasteboardSnapshot?
    private var pendingChangeCount: Int?
    /// Invalidates a scheduled restore that a newer dictation has taken over.
    private var restoreGeneration = 0
    /// The last paste we actually synthesised ⌘V for, and the field it went into. Backtrack
    /// may only ⌘Z when this still describes what is in front (see `BacktrackGuard`).
    private var lastPaste: BacktrackTarget?
    private var lastPasteElement: AXUIElement?

    /// Deliver text to whatever Anthony is typing into.
    ///
    /// Order matters:
    /// 1. snapshot the FULL pasteboard (all items, all types),
    /// 2. re-read secure input and the frontmost app RIGHT NOW,
    /// 3. write our text, 4. synthesise Cmd+V, 5. restore only if nothing else wrote.
    @discardableResult
    func deliver(text: String, requestID: UUID, startedInBundleID: String?, waited: TimeInterval,
                 mayReadField: Bool) -> PasteDecision {
        let decision = ClipboardRestorePolicy.decidePaste(
            secureInputActive: IsSecureEventInputEnabled(),
            frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            bundleIDAtCaptureStart: startedInBundleID,
            waited: waited
        )
        if let code = decision.errorCode {
            FlowLog.failure("paste.blocked", code: code, requestID: requestID)
        }
        if decision.action == .copyOnly(.applicationChanged) {
            FlowLog.event("paste.blocked_app_changed", requestID: requestID)
        }
        let text = decision.shouldPaste && mayReadField ? placedAtCursor(text) : text
        let sent = put(text: text, requestID: requestID, paste: decision.shouldPaste, watchesFocus: true)
        if let reason = sent.copyOnlyReason, decision.shouldPaste {
            return PasteDecision(action: .copyOnly(reason), frontmostAppChanged: decision.frontmostAppChanged)
        }
        return PasteDecision(action: decision.action, frontmostAppChanged: decision.frontmostAppChanged,
                             noTextField: sent == .pasted(noTextField: true))
    }

    private enum Sent: Equatable {
        /// ⌘V went out. With `noTextField` the earlier clipboard is not put back.
        case pasted(noTextField: Bool)
        case copied(CopyOnlyReason)

        var copyOnlyReason: CopyOnlyReason? {
            if case .copied(let reason) = self { reason } else { nil }
        }
    }

    /// A list starts on its own line. The field is read only for text that a line break could change,
    /// and never while Context Awareness is off.
    private func placedAtCursor(_ text: String) -> String {
        guard SmartFormatting.placed(text, before: "x", after: "x") != text, AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
              !AXContextReader.isPrivate(NSWorkspace.shared.frontmostApplication?.bundleIdentifier),
              let element = AXFocus.current(), let selection = AXFocus.selectedRange(element),
              let field = AXFocus.string(element, kAXValueAttribute) else { return text }
        return SmartFormatting.placed(text, in: field, selection: selection, isSingleLine: AXFocus.isSingleLine(element))
    }

    /// Voice Edit: replace the selection that is still highlighted.
    ///
    /// A plain ⌘V is what replaces it — the selection was read, not consumed. The decision
    /// is stricter than a dictation's on purpose: a dictation only ADDS text, so pasting
    /// into whatever is in front now is right; a command REPLACES a selection, and if he
    /// switched apps while the model was working, "whatever is in front now" is somebody
    /// else's paragraph.
    @discardableResult
    func replaceSelection(
        text: String,
        requestID: UUID,
        capturedInBundleID: String?,
        selectionNow: String? = nil,
        selectionAtCapture: String? = nil
    ) -> CommandPasteAction {
        let action = SelectionCapturePolicy.decideReplace(
            secureInputActive: IsSecureEventInputEnabled(),
            frontmostBundleIDNow: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            bundleIDAtCapture: capturedInBundleID,
            selectionNow: selectionNow,
            selectionAtCapture: selectionAtCapture
        )
        if case .copyOnly(let refusal) = action {
            // Named per reason rather than squeezed into one code: `pasteboard_changed` means
            // the CLIPBOARD changed, and using it for "he switched apps" would make the one
            // log line that explains a surprising outcome say the wrong thing.
            switch refusal {
            case .secureInputActive:
                FlowLog.failure("command.replace_blocked", code: .secureInputActive,
                                requestID: requestID)
            case .applicationChanged:
                FlowLog.event("command.replace_blocked_app_changed", requestID: requestID)
            case .selectionChanged:
                FlowLog.event("command.replace_blocked_selection_changed", requestID: requestID)
            case .shortcutUnavailable:
                FlowLog.event("command.shortcut_unavailable", requestID: requestID)
            case .noFrontmostApplication:
                FlowLog.event("command.replace_blocked_no_frontmost", requestID: requestID)
            }
        }
        if let reason = put(text: text, requestID: requestID, paste: action == .replace).copyOnlyReason, action == .replace {
            return .copyOnly(reason == .secureInputActive ? .secureInputActive : .shortcutUnavailable)
        }
        return action
    }

    /// Write our text to the pasteboard and, when allowed, synthesise ⌘V — then hand the
    /// old clipboard back. The single implementation both paths go through, so the
    /// snapshot-carrying and change-count rules cannot diverge between them.
    ///
    /// `watchesFocus` is for a dictation: when the focus clearly takes no text, ⌘V is still sent, because some
    /// apps pass a paste on to their text box, but the words then stay on the clipboard.
    @discardableResult
    private func put(text: String, requestID: UUID, paste: Bool, watchesFocus: Bool = false,
                     validate: () -> Bool = { true }) -> Sent {
        let pasteboard = NSPasteboard.general

        // A restore may still be pending from the delivery before this one — the "two
        // dictations back to back" drill hits this inside the restore window. Taking a
        // fresh snapshot now would capture OUR OWN previous text and later write it onto
        // the clipboard as if it were his. Carry the older snapshot forward instead; it is
        // the real clipboard. Only do so if nothing else has touched the pasteboard since
        // we wrote, otherwise his newer copy wins as usual.
        let saved: PasteboardSnapshot?
        if !paste || IsSecureEventInputEnabled() {
            // Copy-only never restores. Avoid reading the previous clipboard unnecessarily.
            saved = nil
        } else if let pending = pendingSaved, pendingChangeCount == pasteboard.changeCount {
            saved = pending
        } else {
            saved = PasteboardIO.snapshot(pasteboard)
        }
        restoreGeneration &+= 1
        let generation = restoreGeneration

        PasteboardIO.writeDictated(text, briefly: saved?.isEmpty == false, to: pasteboard)
        let changeCountAfterOurWrite = pasteboard.changeCount

        if saved != nil { recordPasteTarget(text: text, requestID: requestID) }
        // Read before ⌘V, from the element the line above already asked for. An app that did not answer
        // there is not asked again, so this never adds a wait for a slow app: no answer pastes as before.
        let role = watchesFocus && saved != nil ? focusRole() : nil
        // If he copied something while the app was asked, the clipboard is his and nothing is said about it.
        let noTextField = PasteTarget.isClearlyNotText(role: role) && pasteboard.changeCount == changeCountAfterOurWrite
        // The words will stay, so they are written again without the mark that says "gone in a moment".
        // Before ⌘V, so the app that pastes never meets an empty clipboard.
        if noTextField, saved?.isEmpty == false { PasteboardIO.writeDictated(text, briefly: false, to: pasteboard) }
        // Clipboard providers and Accessibility may take time. Recheck after both operations,
        // including the deferred second half of Backtrack.
        let valid = saved != nil && validate()
        let secure = IsSecureEventInputEnabled()
        let canPaste = valid && !secure && PersonalFlowInputEvent.postCommand(CGKeyCode(kVK_ANSI_V))
        if paste && !canPaste {
            if secure {
                FlowLog.failure("paste.blocked", code: .secureInputActive, requestID: requestID)
            } else {
                FlowLog.event("paste.shortcut_unavailable", requestID: requestID)
            }
        }
        FlowLog.paste(
            canPaste ? "paste.delivered" : "paste.copy_only",
            requestID: requestID,
            bundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            characters: text.count
        )

        guard canPaste, let saved else {
            // The text is safely on the clipboard and the caller tells him so. Nothing is
            // restored — replacing the clipboard now would take away the only copy of what
            // he just said. Any older debt is dropped for the same reason.
            if saved?.isEmpty == false { PasteboardIO.writeDictated(text, briefly: false, to: pasteboard) }
            pendingSaved = nil
            pendingChangeCount = nil
            lastPaste = nil
            lastPasteElement = nil
            return .copied(secure ? .secureInputActive : .shortcutUnavailable)
        }

        if noTextField {
            FlowLog.role("paste.no_text_field", requestID: requestID, role: role)
        } else {
            FlowLog.role("paste.focus_counted", requestID: requestID, role: role)
        }
        if noTextField {
            // The words may have gone nowhere. Nothing is put back, so the clipboard still holds them, and the
            // caller says so. If he copies something else now, that is his and is left alone.
            pendingSaved = nil
            pendingChangeCount = nil
            return .pasted(noTextField: true)
        }

        pendingSaved = saved
        pendingChangeCount = changeCountAfterOurWrite

        // Give the target app a moment to actually read the pasteboard before putting the
        // old contents back; restoring instantly can beat it to the draw.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, ClipboardRestorePolicy.restoreDelay) * 1_000_000_000))
            guard let self, self.restoreGeneration == generation else { return }  // superseded
            self.restore(saved, changeCountAfterOurWrite: changeCountAfterOurWrite, requestID: requestID)
        }
        return .pasted(noTextField: false)
    }

    /// The role of what had the keyboard when the paste target was recorded. Nil when it cannot be known.
    private func focusRole() -> String? {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
              !AXContextReader.isPrivate(NSWorkspace.shared.frontmostApplication?.bundleIdentifier),
              let element = lastPasteElement else { return nil }
        return AXFocus.string(element, kAXRoleAttribute)
    }

    /// Settle any restore that is still pending, right now, instead of at its deadline.
    ///
    /// There is exactly one owner of "Anthony's real clipboard, temporarily displaced by
    /// our text", and it is this object. Command Mode's ⌘C fallback is a SECOND writer to
    /// the same pasteboard: if it snapshots while a restore is pending it captures OUR
    /// dictated text, restores that, and Paster's own restore then correctly declines
    /// (the change count moved) — leaving his real clipboard gone for good. Calling this
    /// first collapses the two writers back into a sequence (found by review, 2026-08-06).
    func settlePendingRestore(requestID: UUID) {
        guard let saved = pendingSaved, let changeCount = pendingChangeCount else { return }
        restoreGeneration &+= 1  // the scheduled one is now superseded
        restore(saved, changeCountAfterOurWrite: changeCount, requestID: requestID)
    }

    /// Copy without pasting (secure input, or the caller just wants it on the clipboard).
    func copyOnly(text: String) {
        PasteboardIO.writeDictated(text, briefly: false)
    }

    /// He is in another app or field than the one that got the last paste, so there is nothing here to undo.
    /// Some apps name the same field anew each time, so a field with that paste before the cursor is still the one.
    var leftLastPaste: Bool {
        guard let lastPaste, let app = NSWorkspace.shared.frontmostApplication else { return false }
        guard app.processIdentifier == lastPaste.processID else { return true }
        guard !IsSecureEventInputEnabled(), let before = lastPasteElement, let element = AXFocus.current(), !CFEqual(before, element),
              let range = AXFocus.selectedRange(element), let value = AXFocus.string(element, kAXValueAttribute) else { return false }
        return !BacktrackGuard.holds(lastPaste.pastedText, before: range.location, in: value)
    }

    /// Backtrack: undo the last paste with Cmd+Z and paste the raw transcript instead —
    /// but only when `BacktrackGuard` can show ⌘Z would undo OUR paste. Otherwise the raw
    /// text goes to the clipboard and nothing is sent to the app.
    func backtrackWithRaw(rawText: String, requestID: UUID) async -> BacktrackDecision? {
        settlePendingRestore(requestID: requestID)
        let element = lastPasteElement
        let before = observeForBacktrack(element: element, pastedLength: lastPaste?.pastedText.utf16.count ?? 0)
        let decision = BacktrackGuard.decide(requestID: requestID, target: lastPaste, now: before)
        let target = lastPaste
        lastPaste = nil
        lastPasteElement = nil

        func fallback(_ refusal: BacktrackDecision) -> BacktrackDecision {
            if case .copyRawOnly(let reason) = refusal { logBacktrackRefusal(reason, requestID: requestID) }
            copyOnly(text: rawText)
            return refusal
        }

        guard decision == .undoAndPasteRaw, let target else { return fallback(decision) }
        let generation = restoreGeneration
        let clipboard = NSPasteboard.general.changeCount
        guard !IsSecureEventInputEnabled(), PersonalFlowInputEvent.postCommand(CGKeyCode(kVK_ANSI_Z)) else {
            return fallback(.copyRawOnly(.unverifiable))
        }
        try? await Task.sleep(for: .milliseconds(80))
        // A newer delivery or a user copy takes priority over this delayed action.
        guard !Task.isCancelled, restoreGeneration == generation,
              NSPasteboard.general.changeCount == clipboard else { return nil }

        func verify() -> BacktrackDecision {
            let after = observeForBacktrack(element: element, pastedLength: 0)
            return BacktrackGuard.confirmUndo(target: target, before: before, after: after)
        }
        let confirmation = verify()
        guard confirmation == .undoAndPasteRaw else { return fallback(confirmation) }
        if let reason = put(text: rawText, requestID: requestID, paste: true, validate: {
            verify() == .undoAndPasteRaw
        }).copyOnlyReason {
            return .copyRawOnly(reason == .secureInputActive ? .secureInputActive : .unverifiable)
        }
        return .undoAndPasteRaw
    }

    private func logBacktrackRefusal(_ reason: BacktrackRefusal, requestID: UUID) {
        switch reason {
        case .secureInputActive: FlowLog.event("backtrack.refused_secure_input", requestID: requestID)
        case .noRecordedPaste: FlowLog.event("backtrack.refused_no_recorded_paste", requestID: requestID)
        case .differentDictation: FlowLog.event("backtrack.refused_different_dictation", requestID: requestID)
        case .applicationChanged: FlowLog.event("backtrack.refused_app_changed", requestID: requestID)
        case .focusChanged: FlowLog.event("backtrack.refused_focus_changed", requestID: requestID)
        case .fieldEdited: FlowLog.event("backtrack.refused_field_edited", requestID: requestID)
        case .unverifiable: FlowLog.event("backtrack.refused_unverifiable", requestID: requestID)
        }
    }

    // MARK: - Backtrack bookkeeping (Accessibility reads only; nothing is sent)

    private func recordPasteTarget(text: String, requestID: UUID) {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let bundleID = app.bundleIdentifier else {
            lastPaste = nil
            lastPasteElement = nil
            return
        }
        lastPaste = BacktrackTarget(
            requestID: requestID, bundleID: bundleID,
            processID: app.processIdentifier, pastedText: text
        )
        lastPasteElement = AXFocus.current()
    }

    private func observeForBacktrack(element original: AXUIElement?, pastedLength: Int) -> BacktrackObservation {
        let app = NSWorkspace.shared.frontmostApplication
        var observation = BacktrackObservation(
            secureInputActive: IsSecureEventInputEnabled(),
            frontmostBundleID: app?.bundleIdentifier,
            frontmostProcessID: app?.processIdentifier,
            sameFocusedElement: nil,
            selectionLength: nil,
            textBeforeCaret: nil
        )
        guard !observation.secureInputActive, app != nil, AXIsProcessTrusted(),
              let then = original,
              let element = AXFocus.current() else {
            return observation
        }
        observation.sameFocusedElement = CFEqual(then, element)
        guard observation.sameFocusedElement == true else { return observation }

        guard let range = AXFocus.selectedRange(element),
              let value = AXFocus.string(element, kAXValueAttribute) else { return observation }
        observation.selectionLength = range.length
        let ns = value as NSString
        let caret = range.location
        guard caret >= 0, caret <= ns.length else { return observation }
        observation.caretOffset = caret
        observation.fieldLength = ns.length
        if caret >= pastedLength {
            observation.textBeforeCaret = ns.substring(
                with: NSRange(location: caret - pastedLength, length: pastedLength)
            )
        } else {
            observation.textBeforeCaret = ""  // readable, but cannot hold our text
        }
        return observation
    }

    // MARK: - Pasteboard

    private func restore(_ saved: PasteboardSnapshot, changeCountAfterOurWrite: Int, requestID: UUID) {
        let pasteboard = NSPasteboard.general
        pendingSaved = nil
        pendingChangeCount = nil
        let decision = ClipboardRestorePolicy.decideRestore(
            saved: saved,
            changeCountAfterOurWrite: changeCountAfterOurWrite,
            changeCountNow: pasteboard.changeCount
        )
        switch decision {
        case .skipUserChanged:
            // He copied something while we were working. His clipboard wins, always.
            FlowLog.failure("clipboard.restore_skipped", code: .pasteboardChanged, requestID: requestID)
        case .skipNothingSaved:
            FlowLog.event("clipboard.nothing_to_restore", requestID: requestID)
        case .restore:
            let count = PasteboardIO.write(saved, to: pasteboard)
            FlowLog.measurement("clipboard.restored", requestID: requestID, value: count)
        }
    }
}
