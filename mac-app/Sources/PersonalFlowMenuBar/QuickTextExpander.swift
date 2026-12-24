import AppKit
import ApplicationServices
import Carbon.HIToolbox
import PersonalFlowContracts
import PersonalFlowCore

/// Reads the focused field only after a boundary key, and never uses the clipboard.
@MainActor
final class QuickTextExpander {
    private var pending: Task<Void, Never>?
    private struct Undo {
        let element: AXUIElement
        let range: NSRange
        let original: String
        let replacement: String
        let expires: Date
    }
    private var undo: Undo?
    private var entries = QuickTextEntries()

    var canUndo: Bool { undo.map { Date() < $0.expires } ?? false }

    func undoLast() {
        defer { undo = nil }
        guard let undo, Date() < undo.expires, let current = focused(), CFEqual(undo.element, current),
              string(in: undo.range, on: current) == undo.replacement else { return }
        guard
              let priorSelection = AXFocus.selectedRange(current),
              priorSelection.length == 0, priorSelection.location == NSMaxRange(undo.range),
              setSelection(undo.range, on: current) else { return }
        guard let focusedNow = focused(), CFEqual(current, focusedNow),
              AXFocus.selectedRange(current) == undo.range,
              AXFocus.string(current, kAXSelectedTextAttribute) == undo.replacement,
              string(in: undo.range, on: current) == undo.replacement else {
            if AXFocus.selectedRange(current) == undo.range { _ = setSelection(priorSelection, on: current) }
            return
        }
        if AXUIElementSetAttributeValue(current, kAXSelectedTextAttribute as CFString, undo.original as CFString) != .success,
           AXFocus.selectedRange(current) == undo.range {
            _ = setSelection(priorSelection, on: current)
        }
    }

    func cancelPending() {
        pending?.cancel()
        pending = nil
    }

    func stop() {
        pending?.cancel()
        pending = nil
        undo = nil
    }

    func keyDown(isBoundary: Bool, database: FlowDatabase) {
        stop()
        guard isBoundary else { return }
        // Leave the event tap before doing any database or cross-process work.
        let activePID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        pending = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }
            let snippets = self.entries.current(version: database.snippetVersion) { try database.readSnippets() }
            guard !snippets.isEmpty,
                  activePID == NSWorkspace.shared.frontmostApplication?.processIdentifier,
                  AXIsProcessTrusted(), !IsSecureEventInputEnabled(), let initialFocus = focused() else { return }
            do { try await Task.sleep(for: .milliseconds(35)) } catch { return }
            guard !Task.isCancelled else { return }
            guard let current = self.focused(), CFEqual(initialFocus, current) else { return }
            self.expand(snippets: snippets)
            self.pending = nil
        }
    }

    private func focused() -> AXUIElement? {
        guard !IsSecureEventInputEnabled(),
              let app = NSWorkspace.shared.frontmostApplication,
              QuickTextPolicy.permitsApplication(app.bundleIdentifier ?? ""),
              let element = AXFocus.element(inApp: app.processIdentifier, timeout: 0.12) else { return nil }
        let role = AXFocus.string(element, kAXRoleAttribute) ?? ""
        let subrole = AXFocus.string(element, kAXSubroleAttribute) ?? ""
        guard [kAXTextFieldRole as String, kAXTextAreaRole as String].contains(role),
              subrole.isEmpty || subrole == "AXTextArea" || subrole == "AXTextField" else { return nil }
        let metadata = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute]
            .compactMap { AXFocus.string(element, $0) }.joined(separator: " ").lowercased()
        guard !["password", "passcode", "address bar", "search bar", "url", "location bar", "source code", "code editor"]
            .contains(where: { metadata.contains($0) }) else { return nil }
        return element
    }

    private func setSelection(_ range: NSRange, on element: AXUIElement) -> Bool {
        var cfRange = CFRange(location: range.location, length: range.length)
        guard let value = AXValueCreate(.cfRange, &cfRange) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success
    }

    private func string(in range: NSRange, on element: AXUIElement) -> String? {
        var cfRange = CFRange(location: range.location, length: range.length)
        guard let parameter = AXValueCreate(.cfRange, &cfRange) else { return nil }
        var result: CFTypeRef?
        if AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString,
                                                       parameter, &result) == .success,
           let text = result as? String, (text as NSString).length == range.length {
            return text
        }
        // Some text controls lack StringForRange. Limit the fallback to small fields.
        guard let value = AXFocus.string(element, kAXValueAttribute) else { return nil }
        let source = value as NSString
        guard source.length <= 65_536, range.location >= 0, NSMaxRange(range) <= source.length else { return nil }
        return source.substring(with: range)
    }

    private func expand(snippets: [SnippetEntry]) {
        guard let element = focused(), let range = AXFocus.selectedRange(element), range.length == 0,
              range.location > 0 else { return }
        let start = max(0, range.location - 512)
        let window = NSRange(location: start, length: range.location - start)
        guard let value = string(in: window, on: element),
              let localMatch = QuickTextPolicy.match(value: value, selection: NSRange(location: window.length, length: 0),
                                                     snippets: snippets),
              start == 0 || localMatch.range.location > 0 else { return }
        let matchRange = NSRange(location: start + localMatch.range.location, length: localMatch.range.length)
        let original = (value as NSString).substring(with: localMatch.range)
        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable) == .success,
              settable.boolValue,
              let current = focused(), CFEqual(element, current),
              AXFocus.selectedRange(element) == range, string(in: window, on: element) == value,
              setSelection(matchRange, on: element) else { return }
        // Verify the selected text and focus again before modifying anything.
        guard let current = focused(), CFEqual(element, current),
              AXFocus.selectedRange(element) == matchRange,
              AXFocus.string(element, kAXSelectedTextAttribute) == original,
              string(in: window, on: element) == value else {
            if AXFocus.selectedRange(element) == matchRange { _ = setSelection(range, on: element) }
            return
        }
        let result = AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, localMatch.replacement as CFString)
        if result == .success {
            let newRange = NSRange(location: matchRange.location, length: (localMatch.replacement as NSString).length)
            if string(in: newRange, on: element) == localMatch.replacement {
                undo = Undo(element: element, range: newRange, original: original, replacement: localMatch.replacement,
                            expires: Date().addingTimeInterval(15))
            }
        } else if AXFocus.selectedRange(element) == matchRange {
            _ = setSelection(range, on: element)
        }
    }
}
