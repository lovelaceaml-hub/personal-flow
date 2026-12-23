import Foundation
import Testing
@testable import PersonalFlowCore

/// The unit-testable half of docs/CHECKLISTS.md → "Phase 1 — Mac paste matrix". The other
/// half (does Cmd+V actually land in Messages) can only be done by hand; these make sure the
/// judgement behind it is right before Anthony spends a minute on the drill.
private func snapshot(changeCount: Int, types: [String] = ["public.utf8-plain-text"]) -> PasteboardSnapshot {
    PasteboardSnapshot(
        changeCount: changeCount,
        items: [types.map { .init(type: $0, data: Data("x".utf8)) }]
    )
}

@Suite("Paste decision")
struct PasteDecisionTests {
    @Test("A secure field never causes later dictations to stay in copy-only mode")
    func resumesWhenSecureInputClears() {
        let actions = [true, false, true].map { secure in
            ClipboardRestorePolicy.decidePaste(secureInputActive: secure,
                                               frontmostBundleID: "test.editor",
                                               bundleIDAtCaptureStart: "test.editor").action
        }
        #expect(actions == [.copyOnly(.secureInputActive), .paste, .copyOnly(.secureInputActive)])
    }


    @Test("normal case: paste into the frontmost app")
    func pastesNormally() {
        let decision = ClipboardRestorePolicy.decidePaste(
            secureInputActive: false,
            frontmostBundleID: "com.apple.TextEdit",
            bundleIDAtCaptureStart: "com.apple.TextEdit"
        )
        #expect(decision == PasteDecision(action: .paste, frontmostAppChanged: false))
        #expect(decision.shouldPaste)
        #expect(decision.errorCode == nil)
    }

    @Test("secure input active → copy only, NEVER paste")
    func secureInputNeverPastes() {
        for changed in [true, false] {
            let decision = ClipboardRestorePolicy.decidePaste(
                secureInputActive: true,
                frontmostBundleID: "com.apple.Safari",
                bundleIDAtCaptureStart: changed ? "com.apple.TextEdit" : "com.apple.Safari"
            )
            #expect(decision.shouldPaste == false)
            #expect(decision.action == .copyOnly(.secureInputActive))
            #expect(decision.errorCode == .secureInputActive)
        }
    }

    @Test("nothing frontmost → copy only")
    func noFrontmostApp() {
        let decision = ClipboardRestorePolicy.decidePaste(
            secureInputActive: false, frontmostBundleID: nil, bundleIDAtCaptureStart: "com.apple.Notes"
        )
        #expect(decision.action == .copyOnly(.noFrontmostApplication))
    }

    @Test("switching apps mid-dictation still pastes, but the switch is recorded")
    func appChangeIsRecordedNotVetoed() {
        // He looked something up in Safari while the daemon was working. The app in front
        // NOW is the one he is looking at, so that is where the text belongs.
        let decision = ClipboardRestorePolicy.decidePaste(
            secureInputActive: false,
            frontmostBundleID: "com.apple.Safari",
            bundleIDAtCaptureStart: "com.apple.Notes"
        )
        #expect(decision.shouldPaste)
        #expect(decision.frontmostAppChanged)
    }

    @Test("after a long wait a different app gets a copy, not a surprise paste")
    func longWaitInAnotherAppCopies() {
        func action(_ start: String?, _ waited: TimeInterval) -> PasteAction {
            ClipboardRestorePolicy.decidePaste(
                secureInputActive: false, frontmostBundleID: "com.apple.Safari",
                bundleIDAtCaptureStart: start, waited: waited
            ).action
        }
        #expect(action("com.apple.Notes", 20) == .copyOnly(.applicationChanged))
        #expect(action("com.apple.Notes", 2) == .paste)
        #expect(action("com.apple.Safari", 20) == .paste)
        #expect(action(nil, 20) == .paste)
    }

    @Test("secure input wins over everything else")
    func secureInputBeatsMissingApp() {
        let decision = ClipboardRestorePolicy.decidePaste(
            secureInputActive: true, frontmostBundleID: nil, bundleIDAtCaptureStart: nil
        )
        #expect(decision.action == .copyOnly(.secureInputActive))
    }
}

@Suite("Clipboard restore decision")
struct ClipboardRestoreTests {

    @Test("untouched pasteboard → restore what he had")
    func restoresWhenUntouched() {
        let saved = snapshot(changeCount: 40)
        #expect(ClipboardRestorePolicy.decideRestore(
            saved: saved, changeCountAfterOurWrite: 41, changeCountNow: 41
        ) == .restore)
    }

    @Test("he copied something during the dictation → DO NOT clobber it")
    func skipsWhenUserCopied() {
        let saved = snapshot(changeCount: 40)
        #expect(ClipboardRestorePolicy.decideRestore(
            saved: saved, changeCountAfterOurWrite: 41, changeCountNow: 42
        ) == .skipUserChanged)
    }

    @Test("a changeCount that ran backwards (a restart of the pasteboard server) also skips")
    func skipsWhenCountWentBackwards() {
        let saved = snapshot(changeCount: 40)
        #expect(ClipboardRestorePolicy.decideRestore(
            saved: saved, changeCountAfterOurWrite: 41, changeCountNow: 3
        ) == .skipUserChanged)
    }

    @Test("empty pasteboard beforehand → nothing to put back")
    func skipsWhenNothingSaved() {
        let empty = PasteboardSnapshot(changeCount: 40, items: [])
        #expect(ClipboardRestorePolicy.decideRestore(
            saved: empty, changeCountAfterOurWrite: 41, changeCountNow: 41
        ) == .skipNothingSaved)

        let emptyItem = PasteboardSnapshot(changeCount: 40, items: [[]])
        #expect(ClipboardRestorePolicy.decideRestore(
            saved: emptyItem, changeCountAfterOurWrite: 41, changeCountNow: 41
        ) == .skipNothingSaved)
    }

    @Test("a user copy wins even when there was nothing saved, so the log tells the truth")
    func userChangeReportedOverNothingSaved() {
        let empty = PasteboardSnapshot(changeCount: 40, items: [])
        #expect(ClipboardRestorePolicy.decideRestore(
            saved: empty, changeCountAfterOurWrite: 41, changeCountNow: 55
        ) == .skipUserChanged)
    }

    @Test("a snapshot keeps EVERY item and EVERY type, not just the string")
    func snapshotIsFullFidelity() {
        // The drill in CHECKLISTS.md: an image on the clipboard before dictation must come
        // back afterwards. A string-only save would silently destroy it.
        let saved = PasteboardSnapshot(changeCount: 7, items: [
            [.init(type: "public.tiff", data: Data([0x49, 0x49])), .init(type: "public.utf8-plain-text", data: Data("caption".utf8))],
            [.init(type: "public.file-url", data: Data("file:///tmp/a.png".utf8))]
        ])
        #expect(saved.items.count == 2)
        #expect(saved.items[0].count == 2)
        #expect(saved.isEmpty == false)
        #expect(ClipboardRestorePolicy.decideRestore(
            saved: saved, changeCountAfterOurWrite: 8, changeCountNow: 8
        ) == .restore)
    }
}
