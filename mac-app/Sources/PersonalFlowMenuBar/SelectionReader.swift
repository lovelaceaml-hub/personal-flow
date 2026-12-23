import AppKit
import ApplicationServices
import Carbon.HIToolbox
import PersonalFlowCore

/// Reads the selected text for Voice Edit and transforms: Accessibility first, then a simulated ⌘C
/// that puts the clipboard back. The decisions live in `SelectionCapturePolicy`.
@MainActor
final class SelectionReader {
    /// The read whose answer is still wanted. A cancelled or superseded read finishes quietly, and
    /// still gives the clipboard back.
    private var wanted: UUID?

    /// The completion runs once on the main thread, unless the read is cancelled.
    func read(completion: @escaping @MainActor (SelectionOutcome) -> Void) {
        let secure = IsSecureEventInputEnabled()
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        // Refuse a password field before reading anything at all.
        let mayRead = !secure && frontmost != nil
        let accessibilityText = mayRead ? currentAccessibilitySelection() : nil

        func decide(_ copied: String?, secure: Bool) -> SelectionOutcome {
            SelectionCapturePolicy.decideCapture(
                secureInputActive: secure, frontmostBundleID: frontmost,
                accessibilityText: accessibilityText, copiedText: copied
            )
        }
        guard mayRead, SelectionCapturePolicy.shouldTryCopyFallback(accessibilityText: accessibilityText) else {
            completion(decide(nil, secure: secure))
            return
        }
        copyFallback { completion(decide($0, secure: IsSecureEventInputEnabled())) }
    }

    func cancel() { wanted = nil }

    /// What is selected right now, or nil when the app cannot say.
    func currentAccessibilitySelection() -> String? {
        AXFocus.current().flatMap { AXFocus.string($0, kAXSelectedTextAttribute) }
    }

    /// Send ⌘C, watch `changeCount`, then put the old clipboard back. ⌘C is asynchronous, so an
    /// app that has not answered by the timeout had nothing selected.
    private func copyFallback(_ completion: @escaping @MainActor (String?) -> Void) {
        let pasteboard = NSPasteboard.general
        let sourcePID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let saved = PasteboardIO.snapshot(pasteboard)
        let token = UUID()
        wanted = token
        PersonalFlowInputEvent.postCommand(CGKeyCode(kVK_ANSI_C))

        Task { @MainActor in
            let deadline = Date().addingTimeInterval(SelectionCapturePolicy.copyFallbackTimeout)
            var changed = false
            var sameApp = true
            while !changed, sameApp, Date() < deadline {
                try? await Task.sleep(for: .seconds(SelectionCapturePolicy.copyFallbackPollInterval))
                changed = pasteboard.changeCount != saved.changeCount
                sameApp = NSWorkspace.shared.frontmostApplication?.processIdentifier == sourcePID
            }
            let copied = changed && sameApp ? pasteboard.string(forType: .string) : nil
            if changed {
                PasteboardIO.write(saved, to: pasteboard)
                FlowLog.event("command.selection_via_copy")
            }
            guard self.wanted == token else { return }
            self.wanted = nil
            completion(copied)
        }
    }
}
