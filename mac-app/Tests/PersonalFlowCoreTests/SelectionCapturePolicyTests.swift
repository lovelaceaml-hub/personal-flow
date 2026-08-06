import Foundation
import Testing
@testable import PersonalFlowCore

/// Reading a selection and replacing it — the two moments where Command Mode can touch
/// something it should not.

@Suite("Reading the selection")
struct SelectionCaptureTests {

    private func decide(
        secure: Bool = false,
        frontmost: String? = "com.apple.TextEdit",
        ax: String? = nil,
        copied: String? = nil
    ) -> SelectionOutcome {
        SelectionCapturePolicy.decideCapture(
            secureInputActive: secure, frontmostBundleID: frontmost,
            accessibilityText: ax, copiedText: copied
        )
    }

    @Test("a password field refuses before anything is read")
    func secureInputRefuses() {
        // Even with an Accessibility answer sitting right there: the refusal is about not
        // reading a password, so it cannot be conditional on what the read returned.
        #expect(decide(secure: true, ax: "hunter2") == .refused(.secureInput))
        #expect(decide(secure: true, copied: "hunter2") == .refused(.secureInput))
    }

    @Test("nothing frontmost means there is nothing to rewrite")
    func noFrontmost() {
        #expect(decide(frontmost: nil, ax: "some text") == .refused(.noFrontmostApplication))
    }

    @Test("Accessibility wins when it has an answer")
    func accessibilityFirst() {
        #expect(decide(ax: "the real selection", copied: "stale clipboard")
            == .text("the real selection"))
    }

    @Test("the clipboard fallback is used only when Accessibility gave nothing")
    func copyFallback() {
        #expect(decide(ax: nil, copied: "from the clipboard") == .text("from the clipboard"))
        #expect(SelectionCapturePolicy.shouldTryCopyFallback(accessibilityText: nil))
    }

    @Test("an Accessibility answer of \"\" means nothing is selected — do not churn his clipboard")
    func emptyAXIsAnAnswer() {
        // The distinction that matters: "" is the app saying nothing is selected, and nil
        // is the app not answering. Only the second earns a synthesised ⌘C.
        #expect(!SelectionCapturePolicy.shouldTryCopyFallback(accessibilityText: ""))
        #expect(decide(ax: "") == .empty)
    }

    @Test("whitespace is not a selection")
    func whitespaceIsEmpty() {
        #expect(decide(ax: "   \n\t ") == .empty)
        #expect(decide(ax: nil, copied: "\n\n") == .empty)
    }

    @Test("neither reader found anything")
    func nothingAnywhere() {
        #expect(decide(ax: nil, copied: nil) == .empty)
    }

    @Test("the selection is carried verbatim, with its own spacing intact")
    func verbatim() {
        // The rewrite replaces this text character for character, so trimming here would
        // silently eat his indentation.
        let indented = "    - a bullet with leading spaces\n"
        #expect(decide(ax: indented) == .text(indented))
    }

    @Test("every refusal has a sentence that says what to do")
    func refusalsSpeak() {
        for refusal in [SelectionRefusal.secureInput, .noFrontmostApplication] {
            #expect(!SelectionCapturePolicy.message(for: refusal).isEmpty)
        }
        #expect(SelectionCapturePolicy.nothingSelectedMessage.contains("Select some text first"))
    }
}

@Suite("Replacing the selection")
struct SelectionReplaceTests {

    private func decide(
        secure: Bool = false, now: String? = "com.apple.TextEdit",
        atCapture: String? = "com.apple.TextEdit"
    ) -> CommandPasteAction {
        SelectionCapturePolicy.decideReplace(
            secureInputActive: secure, frontmostBundleIDNow: now, bundleIDAtCapture: atCapture
        )
    }

    @Test("same app, no secure input → replace")
    func replaces() {
        #expect(decide() == .replace)
    }

    @Test("switching apps means the rewrite is copied, never pasted over someone else's text")
    func appChanged() {
        // This is stricter than a dictation's rule, deliberately. A dictation only ADDS
        // text; a command REPLACES a selection, and the selection it was told about is in
        // the other app.
        #expect(decide(now: "com.apple.Safari") == .copyOnly(.applicationChanged))
    }

    @Test("a password field that appeared while the model was working blocks the paste too")
    func secureInputAtPasteTime() {
        #expect(decide(secure: true) == .copyOnly(.secureInputActive))
    }

    @Test("nothing frontmost blocks the paste")
    func nothingFrontmost() {
        #expect(decide(now: nil) == .copyOnly(.noFrontmostApplication))
    }

    @Test("secure input outranks a changed app, so the message names the real reason")
    func secureInputWins() {
        #expect(decide(secure: true, now: "com.apple.Safari") == .copyOnly(.secureInputActive))
    }

    @Test("every refusal tells him where the rewrite went")
    func refusalsMentionTheClipboard() {
        for refusal in [
            CommandPasteRefusal.secureInputActive, .applicationChanged, .noFrontmostApplication
        ] {
            #expect(SelectionCapturePolicy.message(for: refusal).contains("⌘V"))
        }
    }
}
