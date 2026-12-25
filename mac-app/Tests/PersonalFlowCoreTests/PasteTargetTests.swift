import Testing
@testable import PersonalFlowCore

/// What counts as "no text field" when the paste is sent. Whether the words arrive can only be seen by hand.
@Suite("Paste target")
struct PasteTargetTests {
    @Test("A plain control takes no text", arguments: ["AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton",
                                                       "AXMenuButton", "AXSlider", "AXImage"])
    func controlsTakeNoText(role: String) {
        #expect(PasteTarget.isClearlyNotText(role: role))
    }

    @Test("A text field, and everything an app that takes a paste may call itself, pastes as before",
          arguments: ["AXTextField", "AXTextArea", "AXComboBox", "AXWebArea", "AXGroup", "AXScrollArea", "AXTable",
                      "AXOutline", "AXRow", "AXCell", "AXList", "AXLayoutArea", "AXWindow", "AXUnknown", "MadeUpRole", ""])
    func theRestIsNotJudged(role: String) {
        #expect(!PasteTarget.isClearlyNotText(role: role))
    }

    @Test("No answer from the app is not a judgement")
    func noAnswerPastesAsBefore() {
        #expect(!PasteTarget.isClearlyNotText(role: nil))
    }

    @Test("Only roles from the two fixed lists are ever logged, so no text from an app can reach the log")
    func onlyKnownRolesAreLogged() {
        #expect(PasteTarget.loggedRole("AXButton") == "AXButton")
        #expect(PasteTarget.loggedRole("AXTable") == "AXTable")
        #expect(PasteTarget.loggedRole("AXTextArea") == nil)
        #expect(PasteTarget.loggedRole("Lunch with Sam at noon") == nil)
        #expect(PasteTarget.loggedRole(nil) == nil)
        #expect(PasteTarget.rolesWithoutText.isDisjoint(with: PasteTarget.rolesCounted))
    }

    @Test("A paste decision says nothing about a missing text field unless it was found")
    func decisionsDefaultToAField() {
        let decision = ClipboardRestorePolicy.decidePaste(secureInputActive: false, frontmostBundleID: "test.editor",
                                                          bundleIDAtCaptureStart: "test.editor")
        #expect(!decision.noTextField)
        #expect(decision == PasteDecision(action: .paste, frontmostAppChanged: false))
        #expect(decision != PasteDecision(action: .paste, frontmostAppChanged: false, noTextField: true))
    }
}
