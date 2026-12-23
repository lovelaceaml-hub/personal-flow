import AppKit
import ApplicationServices
import Carbon.HIToolbox
import PersonalFlowContracts

@MainActor
enum AXContextReader {
    private static let privateApps: Set<String> = [
        "com.1password.1password",
        "com.apple.keychainaccess",
        "com.apple.Passwords",
        "com.bitwarden.desktop",
        "com.lastpass.LastPass",
    ]

    static func captureContext(enabled: Bool) -> FieldContext {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return FieldContext(isEditableField: false)
        }
        let bundleID = app.bundleIdentifier ?? ""
        let appName = app.localizedName ?? ""

        if IsSecureEventInputEnabled() {
            return FieldContext(appName: appName, bundleID: bundleID, isEditableField: true)
        }

        if privateApps.contains(bundleID) {
            return FieldContext(appName: appName, bundleID: bundleID, isEditableField: true)
        }

        guard enabled, AXIsProcessTrusted() else {
            return FieldContext(appName: appName, bundleID: bundleID, isEditableField: true)
        }

        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        let windowTitle = AXFocus.element(AXFocus.attribute(appElement, kAXFocusedWindowAttribute))
            .flatMap { AXFocus.string($0, kAXTitleAttribute) } ?? ""

        guard let element = AXFocus.element(inApp: app.processIdentifier) else {
            // Finder with no focused field -> Desktop / Quick Notes candidate
            let editable = bundleID != "com.apple.finder"
            return FieldContext(appName: appName, bundleID: bundleID, windowTitle: windowTitle, isEditableField: editable)
        }

        let role = AXFocus.string(element, kAXRoleAttribute) ?? ""
        let subrole = AXFocus.string(element, kAXSubroleAttribute)
        if role == "AXSecureTextField" || subrole == "AXSecureTextField" {
            return FieldContext(appName: appName, bundleID: bundleID, isEditableField: true)
        }

        // Finder desktop icons / background groups are clearly non-editable.
        if bundleID == "com.apple.finder" && role != (kAXTextFieldRole as String) && role != (kAXTextAreaRole as String) {
            return FieldContext(appName: appName, bundleID: bundleID, windowTitle: windowTitle, isEditableField: false)
        }

        // Capped and scrubbed of secrets, because this text is sent to the writing provider.
        let text = AXFocus.string(element, kAXValueAttribute) ?? ""
        let surrounding = text.isEmpty
            ? "" : ReferenceContextPolicy.window(text: text, selection: AXFocus.selectedRange(element))

        return FieldContext(
            appName: appName,
            bundleID: bundleID,
            windowTitle: windowTitle,
            surroundingText: surrounding,
            isEditableField: true,
            // Only a search field is sure to hold one line. A plain text field may wrap or be a message box.
            isSingleLine: subrole == (kAXSearchFieldSubrole as String)
        )
    }
}
