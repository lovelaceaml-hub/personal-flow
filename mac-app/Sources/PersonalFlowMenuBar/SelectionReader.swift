import AppKit
import ApplicationServices
import Carbon.HIToolbox
import PersonalFlowCore

/// Reads whatever Anthony has highlighted, for Command Mode (PLAN.md Phase 4:
/// "AX selected-text read; fallback simulated ⌘C with full pasteboard preservation").
///
/// All the judgement is in `SelectionCapturePolicy`; this file only talks to the OS.
///
/// Two things here are correctness, not polish:
///
/// - **A messaging timeout on the Accessibility read.** `AXUIElementCopyAttributeValue`
///   is a synchronous call into ANOTHER process. Against an app that is beachballing it
///   blocks the caller — and the caller here is the main thread of a menu-bar app that also
///   owns the dictation hotkey. Half a second is the ceiling; past that we fall through to
///   the clipboard, which cannot hang.
/// - **⌘C only when Accessibility gave no answer at all.** An AX read that succeeds and
///   returns "" is the app saying "nothing is selected", and copying on top of that would
///   churn his clipboard to learn what we already know.
@MainActor
final class SelectionReader {

    /// How long to let another process think before giving up on the Accessibility read.
    private static let axMessagingTimeout: Float = 0.5

    private var pollWork: Task<Void, Never>?
    /// Set while a ⌘C fallback is in flight. `cancel()` stops us CARING about the answer;
    /// it must never stop us putting his clipboard back.
    private var abandoned = false

    /// Read the selection. The completion always runs, exactly once, on the main thread.
    func read(completion: @escaping @MainActor (SelectionOutcome, SelectionSource?) -> Void) {
        let secure = IsSecureEventInputEnabled()
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier

        // Refuse before reading anything at all. By the time a password had been read it
        // would already be in a wav and on its way to a model.
        if secure || frontmost == nil {
            completion(
                SelectionCapturePolicy.decideCapture(
                    secureInputActive: secure,
                    frontmostBundleID: frontmost,
                    accessibilityText: nil,
                    copiedText: nil
                ),
                nil
            )
            return
        }

        let accessibilityText = readAccessibilitySelectedText()
        if !SelectionCapturePolicy.shouldTryCopyFallback(accessibilityText: accessibilityText) {
            let outcome = SelectionCapturePolicy.decideCapture(
                secureInputActive: secure,
                frontmostBundleID: frontmost,
                accessibilityText: accessibilityText,
                copiedText: nil
            )
            completion(outcome, outcome.isText ? .accessibility : nil)
            return
        }

        copyFallback { copied in
            let outcome = SelectionCapturePolicy.decideCapture(
                secureInputActive: IsSecureEventInputEnabled(),
                frontmostBundleID: frontmost,
                accessibilityText: accessibilityText,
                copiedText: copied
            )
            completion(outcome, outcome.isText ? .copyFallback : nil)
        }
    }

    /// Stop caring about the result. The ⌘C fallback, if one is running, keeps going to
    /// completion — because it OWES Anthony his clipboard back, and a cancelled read that
    /// skipped the restore left the selection sitting on his pasteboard with his previous
    /// item gone (found by review, 2026-08-06).
    func cancel() {
        abandoned = true
    }

    /// What is highlighted RIGHT NOW, or nil when the app cannot say.
    ///
    /// Used immediately before a rewrite is pasted. `nil` means "cannot verify", never
    /// "changed" — the apps that need the ⌘C fallback never answer this, and treating
    /// silence as a mismatch would make Command Mode work only where Accessibility does.
    func currentAccessibilitySelection() -> String? {
        readAccessibilitySelectedText()
    }

    // MARK: - Accessibility

    private func readAccessibilitySelectedText() -> String? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, Self.axMessagingTimeout)

        var focusedValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            system, kAXFocusedUIElementAttribute as CFString, &focusedValue
        ) == .success,
            let focusedValue,
            CFGetTypeID(focusedValue) == AXUIElementGetTypeID()
        else { return nil }

        // `unsafeDowncast` on a CFTypeRef whose type id we just checked — the standard
        // spelling for this API, and the check above is what makes it safe.
        let element = unsafeDowncast(focusedValue as AnyObject, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(element, Self.axMessagingTimeout)

        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element, kAXSelectedTextAttribute as CFString, &selected
        ) == .success else { return nil }
        return selected as? String
    }

    // MARK: - The ⌘C fallback

    /// Synthesise ⌘C, watch `changeCount`, then put the old clipboard back.
    ///
    /// `changeCount` is the only honest signal here. ⌘C is asynchronous, so "the pasteboard
    /// has not changed yet" and "there was nothing to copy" look identical until the
    /// timeout expires — and an app that never answers means nothing was selected, which is
    /// exactly what we report.
    ///
    /// Restore a copy observed while the request is active. Leave later changes alone.
    private func copyFallback(_ completion: @escaping @MainActor (String?) -> Void) {
        let pasteboard = NSPasteboard.general
        let sourcePID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let saved = PasteboardIO.snapshot(pasteboard)
        let before = pasteboard.changeCount
        abandoned = false

        synthesizeCommandC()

        let deadline = Date().addingTimeInterval(SelectionCapturePolicy.copyFallbackTimeout)
        func finish(_ copied: String?) {
            // We wrote nothing ourselves — the app did, in response to our keystroke — so
            // there is no changeCount of "ours" to guard against and nothing is waiting to
            // read it. Restoring immediately is right.
            if copied != nil {
                PasteboardIO.write(saved, to: NSPasteboard.general)
            }
            pollWork = nil
            let wasAbandoned = abandoned
            abandoned = false
            guard !wasAbandoned else { return }
            completion(copied)
        }

        pollWork = Task { @MainActor [weak self] in
            let interval = UInt64(max(0, SelectionCapturePolicy.copyFallbackPollInterval) * 1_000_000_000)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: interval)
                guard !Task.isCancelled, self != nil else { return }
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == sourcePID else {
                    finish(nil)
                    return
                }
                if NSPasteboard.general.changeCount != before {
                    let copied = NSPasteboard.general.string(forType: .string)
                    FlowLog.event("command.selection_via_copy")
                    finish(copied)
                    return
                }
                if Date() >= deadline {
                    finish(nil)
                    return
                }
            }
        }
    }

    /// Needs Accessibility, like the ⌘V in `Paster`. Posted to the HID tap so it reaches
    /// whatever is frontmost.
    private func synthesizeCommandC() {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let c = CGKeyCode(kVK_ANSI_C)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: c, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: c, keyDown: false)
        else { return }
        down.flags = .maskCommand
        up.flags = .maskCommand
        PersonalFlowInputEvent.post(down)
        PersonalFlowInputEvent.post(up)
    }
}

private extension SelectionOutcome {
    var isText: Bool {
        if case .text = self { return true }
        return false
    }
}
