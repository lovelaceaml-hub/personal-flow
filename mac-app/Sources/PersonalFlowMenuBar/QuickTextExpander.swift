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

    var canUndo: Bool { undo.map { Date() < $0.expires } ?? false }

    func undoLast() {
        defer { undo = nil }
        guard let undo, Date() < undo.expires, let current = focused(), CFEqual(undo.element, current),
              string(in: undo.range, on: current) == undo.replacement else { return }
        guard
              let priorSelection = selection(current),
              priorSelection.length == 0, priorSelection.location == NSMaxRange(undo.range),
              setSelection(undo.range, on: current) else { return }
        guard let focusedNow = focused(), CFEqual(current, focusedNow),
              selection(current) == undo.range,
              (attribute(current, kAXSelectedTextAttribute) as? String) == undo.replacement,
              string(in: undo.range, on: current) == undo.replacement else {
            if selection(current) == undo.range { _ = setSelection(priorSelection, on: current) }
            return
        }
        if AXUIElementSetAttributeValue(current, kAXSelectedTextAttribute as CFString, undo.original as CFString) != .success,
           selection(current) == undo.range {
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
            let snippets = database.listSnippets()
            guard snippets.contains(where: { $0.quickText == true && $0.deletedAt == nil }),
                  activePID == NSWorkspace.shared.frontmostApplication?.processIdentifier,
                  AXIsProcessTrusted(), !IsSecureEventInputEnabled(), let initialFocus = focused() else { return }
            do { try await Task.sleep(for: .milliseconds(35)) } catch { return }
            guard !Task.isCancelled else { return }
            guard let current = self.focused(), CFEqual(initialFocus, current) else { return }
            self.expand(snippets: snippets)
            self.pending = nil
        }
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }

    private func focused() -> AXUIElement? {
        guard !IsSecureEventInputEnabled(),
              let app = NSWorkspace.shared.frontmostApplication,
              QuickTextPolicy.permitsApplication(app.bundleIdentifier ?? "") else { return nil }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.12)
        guard let value = attribute(application, kAXFocusedUIElementAttribute),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = value as! AXUIElement
        let role = attribute(element, kAXRoleAttribute) as? String ?? ""
        let subrole = attribute(element, kAXSubroleAttribute) as? String ?? ""
        guard [kAXTextFieldRole as String, kAXTextAreaRole as String].contains(role),
              subrole.isEmpty || subrole == "AXTextArea" || subrole == "AXTextField" else { return nil }
        let metadata = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute]
            .compactMap { attribute(element, $0) as? String }.joined(separator: " ").lowercased()
        guard !["password", "passcode", "address bar", "search bar", "url", "location bar", "source code", "code editor"]
            .contains(where: { metadata.contains($0) }) else { return nil }
        return element
    }

    private func selection(_ element: AXUIElement) -> NSRange? {
        guard let value = attribute(element, kAXSelectedTextRangeAttribute),
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange(location: 0, length: 0)
        guard AXValueGetValue(value as! AXValue, .cfRange, &range), range.location >= 0, range.length >= 0 else { return nil }
        return NSRange(location: range.location, length: range.length)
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
        guard let value = attribute(element, kAXValueAttribute) as? String else { return nil }
        let source = value as NSString
        guard source.length <= 65_536, range.location >= 0, NSMaxRange(range) <= source.length else { return nil }
        return source.substring(with: range)
    }

    private func expand(snippets: [SnippetEntry]) {
        guard let element = focused(), let range = selection(element), range.length == 0,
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
              selection(element) == range, string(in: window, on: element) == value,
              setSelection(matchRange, on: element) else { return }
        // Verify the selected text and focus again before modifying anything.
        guard let current = focused(), CFEqual(element, current),
              selection(element) == matchRange,
              (attribute(element, kAXSelectedTextAttribute) as? String) == original,
              string(in: window, on: element) == value else {
            if selection(element) == matchRange { _ = setSelection(range, on: element) }
            return
        }
        let result = AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, localMatch.replacement as CFString)
        if result == .success {
            let newRange = NSRange(location: matchRange.location, length: (localMatch.replacement as NSString).length)
            if string(in: newRange, on: element) == localMatch.replacement {
                undo = Undo(element: element, range: newRange, original: original, replacement: localMatch.replacement,
                            expires: Date().addingTimeInterval(15))
            }
        } else if selection(element) == matchRange {
            _ = setSelection(range, on: element)
        }
    }
}
