import AppKit
import Carbon.HIToolbox
import PersonalFlowCore

/// The AppKit half of the paste. All the judgement lives in `ClipboardRestorePolicy`
/// (pure, unit-tested); this file only does what it is told to the real pasteboard.
@MainActor
final class Paster {

    /// Deliver text to whatever Anthony is typing into.
    ///
    /// Order matters, and matches docs/CHECKLISTS.md "Phase 1 — Mac paste matrix":
    /// 1. snapshot the FULL pasteboard (all items, all types),
    /// 2. re-read secure input and the frontmost app RIGHT NOW,
    /// 3. write our text, 4. synthesise Cmd+V, 5. restore only if nothing else wrote.
    @discardableResult
    func deliver(text: String, requestID: UUID, startedInBundleID: String?) -> PasteDecision {
        let pasteboard = NSPasteboard.general
        let saved = snapshot(pasteboard)

        let decision = ClipboardRestorePolicy.decidePaste(
            secureInputActive: IsSecureEventInputEnabled(),
            frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            bundleIDAtCaptureStart: startedInBundleID
        )

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let changeCountAfterOurWrite = pasteboard.changeCount

        FlowLog.paste(
            decision.shouldPaste ? "paste.delivered" : "paste.copy_only",
            requestID: requestID,
            bundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            characters: text.count
        )
        if let code = decision.errorCode {
            FlowLog.failure("paste.blocked", code: code, requestID: requestID)
        }

        guard decision.shouldPaste else {
            // Secure input: the text is safely on the clipboard and the caller tells him so.
            // Nothing is restored — replacing the clipboard now would take away the only
            // copy of what he just said.
            return decision
        }

        synthesizeCommandV()

        // Give the target app a moment to actually read the pasteboard before putting the
        // old contents back; restoring instantly can beat it to the draw.
        DispatchQueue.main.asyncAfter(deadline: .now() + ClipboardRestorePolicy.restoreDelay) { [weak self] in
            self?.restore(saved, changeCountAfterOurWrite: changeCountAfterOurWrite, requestID: requestID)
        }
        return decision
    }

    /// Copy without pasting (secure input, or the caller just wants it on the clipboard).
    func copyOnly(text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    // MARK: - Pasteboard

    /// Every item, every type. An image, some RTF or a list of file URLs must survive a
    /// dictation — a string-only save would hand back a broken clipboard.
    private func snapshot(_ pasteboard: NSPasteboard) -> PasteboardSnapshot {
        var items: [[String: Data]] = []
        for item in pasteboard.pasteboardItems ?? [] {
            var stored: [String: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    stored[type.rawValue] = data
                }
            }
            items.append(stored)
        }
        return PasteboardSnapshot(changeCount: pasteboard.changeCount, items: items)
    }

    private func restore(_ saved: PasteboardSnapshot, changeCountAfterOurWrite: Int, requestID: UUID) {
        let pasteboard = NSPasteboard.general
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
            let items = saved.items.map { stored -> NSPasteboardItem in
                let item = NSPasteboardItem()
                for (type, data) in stored {
                    item.setData(data, forType: NSPasteboard.PasteboardType(type))
                }
                return item
            }
            pasteboard.clearContents()
            pasteboard.writeObjects(items)
            FlowLog.measurement("clipboard.restored", requestID: requestID, value: items.count)
        }
    }

    // MARK: - Keystroke

    /// Needs Accessibility. Posted to the HID tap so it reaches whatever is frontmost.
    private func synthesizeCommandV() {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let v = CGKeyCode(kVK_ANSI_V)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: false) else { return }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}
