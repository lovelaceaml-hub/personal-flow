import AppKit
import ApplicationServices

/// Which text field has the keyboard. Every read is a call into another app, so each one is
/// limited in time: an app that has stopped responding must not freeze the dictation key.
@MainActor
enum AXFocus {
    /// Applies to every Accessibility call this app makes.
    static func limitWaiting() {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.25)
    }

    /// The focused element anywhere. Floating panels such as Spotlight are not the frontmost app,
    /// and some apps only answer when asked directly, so try both.
    static func current() -> AXUIElement? {
        element(attribute(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute))
            ?? NSWorkspace.shared.frontmostApplication.flatMap { element(inApp: $0.processIdentifier) }
    }

    static func element(inApp pid: pid_t, timeout: Float? = nil) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        if let timeout { AXUIElementSetMessagingTimeout(app, timeout) }
        return element(attribute(app, kAXFocusedUIElementAttribute))
    }

    nonisolated static func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value as AnyObject, to: AXUIElement.self)
    }

    nonisolated static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }

    nonisolated static func string(_ element: AXUIElement, _ name: String) -> String? {
        attribute(element, name) as? String
    }

    /// Only a search field is sure to hold one line. A plain text field may wrap or be a message box.
    static func isSingleLine(_ element: AXUIElement) -> Bool {
        string(element, kAXSubroleAttribute) == (kAXSearchFieldSubrole as String)
    }

    static func selectedRange(_ element: AXUIElement) -> NSRange? {
        guard let value = attribute(element, kAXSelectedTextRangeAttribute),
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange(location: 0, length: 0)
        guard AXValueGetValue(value as! AXValue, .cfRange, &range), range.location >= 0, range.length >= 0 else {
            return nil
        }
        return NSRange(location: range.location, length: range.length)
    }
}
