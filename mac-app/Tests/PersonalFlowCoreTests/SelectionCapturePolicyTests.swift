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

@Suite("Phase 4 review regressions")
struct Phase4ReviewRegressionTests {

    @Test("a different selection in the SAME app is not replaced")
    func selectionChangedIsRefused() {
        // A command takes seconds. Highlighting something else while it works is ordinary,
        // and that other text is recorded NOWHERE — replacing it would be the one
        // unrecoverable outcome this feature has.
        let action = SelectionCapturePolicy.decideReplace(
            secureInputActive: false,
            frontmostBundleIDNow: "com.apple.TextEdit",
            bundleIDAtCapture: "com.apple.TextEdit",
            selectionNow: "something else he highlighted while waiting",
            selectionAtCapture: "the sentence the rewrite was made from"
        )
        #expect(action == .copyOnly(.selectionChanged))
    }

    @Test("the same selection still replaces")
    func sameSelectionReplaces() {
        let text = "the sentence the rewrite was made from"
        #expect(SelectionCapturePolicy.decideReplace(
            secureInputActive: false,
            frontmostBundleIDNow: "com.apple.TextEdit",
            bundleIDAtCapture: "com.apple.TextEdit",
            selectionNow: text, selectionAtCapture: text
        ) == .replace)
    }

    @Test("an app that cannot report its selection is NOT treated as a mismatch")
    func unverifiableStillReplaces() {
        // Every app that needs the ⌘C fallback answers nil here. Refusing on nil would
        // leave Command Mode working only where Accessibility works, which is most of the
        // apps it is least needed in.
        #expect(SelectionCapturePolicy.decideReplace(
            secureInputActive: false,
            frontmostBundleIDNow: "com.microsoft.VSCode",
            bundleIDAtCapture: "com.microsoft.VSCode",
            selectionNow: nil, selectionAtCapture: "whatever he selected"
        ) == .replace)
    }

    @Test("a changed app still outranks a changed selection in the message")
    func appChangeWins() {
        #expect(SelectionCapturePolicy.decideReplace(
            secureInputActive: false,
            frontmostBundleIDNow: "com.apple.Safari",
            bundleIDAtCapture: "com.apple.TextEdit",
            selectionNow: "x", selectionAtCapture: "y"
        ) == .copyOnly(.applicationChanged))
    }

    @Test("the ⌘C fallback waits as long as the paste path learned to wait")
    func copyTimeoutMatchesTheLesson() {
        // Phase 1 bug #3: a cold app took >200 ms to handle its first paste and needed
        // 1.5 s. The apps that need this fallback are that same class, so 0.6 s reported
        // "nothing was selected" about text that was plainly selected.
        #expect(SelectionCapturePolicy.copyFallbackTimeout >= 1.0)
        #expect(SelectionCapturePolicy.copyFallbackLateGrace > 0)
    }
}
