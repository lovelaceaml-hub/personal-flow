import AppKit
import ApplicationServices
import Carbon.HIToolbox
import PersonalFlowContracts
import PersonalFlowCore

@MainActor
enum AXContextReader {
    static let defaultDenylist: Set<String> = [
        "com.1password.1password",
        "com.apple.keychainaccess",
        "com.apple.Passwords",
        "com.bitwarden.desktop",
        "com.lastpass.LastPass",
    ]

    static func captureContext(enabled: Bool, customDenylist: [String] = []) -> FieldContext {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return FieldContext(isEditableField: false)
        }
        let bundleID = app.bundleIdentifier ?? ""
        let appName = app.localizedName ?? ""

        if IsSecureEventInputEnabled() {
            return FieldContext(appName: appName, bundleID: bundleID, isEditableField: true)
        }

        var denylist = defaultDenylist
        for b in customDenylist where !b.isEmpty { denylist.insert(b) }
        if denylist.contains(bundleID) {
            return FieldContext(appName: appName, bundleID: bundleID, isEditableField: true)
        }

        guard enabled, AXIsProcessTrusted() else {
            return FieldContext(appName: appName, bundleID: bundleID, isEditableField: true)
        }

        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        var focusedRef: CFTypeRef?
        let focusErr = AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &focusedRef)

        var windowTitle = ""
        var focusedWindowRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindowRef) == .success,
           let windowEl = focusedWindowRef {
            var titleRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(windowEl as! AXUIElement, kAXTitleAttribute as CFString, &titleRef) == .success,
               let title = titleRef as? String {
                windowTitle = title
            }
        }

        guard focusErr == .success, let focused = focusedRef else {
            // Finder with no focused field -> Desktop / Quick Notes candidate
            let editable = bundleID != "com.apple.finder"
            return FieldContext(appName: appName, bundleID: bundleID, windowTitle: windowTitle, isEditableField: editable)
        }

        let element = focused as! AXUIElement
        var roleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef)
        let role = (roleRef as? String) ?? ""

        if role == "AXSecureTextField" {
            return FieldContext(appName: appName, bundleID: bundleID, isEditableField: true)
        }

        var subroleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subroleRef)
        let subrole = (subroleRef as? String) ?? ""
        if subrole == "AXSecureTextField" {
            return FieldContext(appName: appName, bundleID: bundleID, isEditableField: true)
        }

        // Finder desktop icons / background groups are clearly non-editable.
        if bundleID == "com.apple.finder" && role != (kAXTextFieldRole as String) && role != (kAXTextAreaRole as String) {
            return FieldContext(appName: appName, bundleID: bundleID, windowTitle: windowTitle, isEditableField: false)
        }

        var surrounding = ""
        var valueRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success,
           let text = valueRef as? String, !text.isEmpty {
            surrounding = extractWindow(text: text, element: element)
        }

        return FieldContext(
            appName: appName,
            bundleID: bundleID,
            windowTitle: windowTitle,
            surroundingText: surrounding,
            isEditableField: true
        )
    }

    /// Capped and secret-scrubbed by `ReferenceContextPolicy` — this text is uploaded to
    /// the cloud polisher, so it must never be "the whole selected document".
    private static func extractWindow(text: String, element: AXUIElement) -> String {
        var selection: NSRange?
        var rangeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
           let axVal = rangeRef, CFGetTypeID(axVal) == AXValueGetTypeID() {
            var cfRange = CFRange(location: 0, length: 0)
            if AXValueGetValue(axVal as! AXValue, .cfRange, &cfRange) {
                selection = NSRange(location: cfRange.location, length: cfRange.length)
            }
        }
        return ReferenceContextPolicy.window(text: text, selection: selection)
    }
}
