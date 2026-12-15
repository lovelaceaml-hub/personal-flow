import Foundation
import Testing
@testable import PersonalFlowCore
import PersonalFlowContracts

// Fixes for the three Mac findings in the 2026-11-30 adversarial review.

// MARK: - 1. Reference context sent to the cloud polisher

@Suite("Reference context cap and redaction")
struct ReferenceContextPolicyTests {

    @Test("a huge selected document is never sent whole")
    func hugeSelectionIsCapped() {
        let doc = String(repeating: "line of config text\n", count: 5_000)  // ~100 KB
        let ns = doc as NSString
        let out = ReferenceContextPolicy.window(
            text: doc, selection: NSRange(location: 0, length: ns.length)
        )
        #expect((out as NSString).length <= ReferenceContextPolicy.maxCharacters)
    }

    @Test("a long selection is left out; text around it is kept")
    func longSelectionOmitted() {
        let before = "Dear team, "
        let selected = String(repeating: "S", count: 1_000)
        let after = " Thanks."
        let text = before + selected + after
        let out = ReferenceContextPolicy.window(
            text: text,
            selection: NSRange(location: (before as NSString).length, length: (selected as NSString).length)
        )
        #expect(out.contains("Dear team,"))
        #expect(out.contains("Thanks."))
        #expect(!out.contains("SSSSSSSSSS"))
    }

    @Test("a short selection plus surroundings is kept as before")
    func shortSelectionKept() {
        let text = "Hello Kubernetes world"
        let out = ReferenceContextPolicy.window(text: text, selection: NSRange(location: 6, length: 10))
        #expect(out == text)
    }

    @Test("no caret: only the tail of the field, capped")
    func noSelectionTail() {
        let text = String(repeating: "a", count: 5_000) + "END"
        let out = ReferenceContextPolicy.window(text: text, selection: nil)
        #expect(out.hasSuffix("END"))
        #expect((out as NSString).length <= 2 * ReferenceContextPolicy.sideCharacters)
    }

    @Test("an out-of-range caret does not crash")
    func outOfRangeCaret() {
        let out = ReferenceContextPolicy.window(text: "short", selection: NSRange(location: 99, length: 5))
        #expect(out == "short")
    }

    @Test("emoji at the cut boundary stays valid text")
    func composedCharacterBoundary() {
        let text = String(repeating: "👍🏽", count: 600)
        let out = ReferenceContextPolicy.window(text: text, selection: NSRange(location: 600, length: 0))
        #expect((out as NSString).length <= ReferenceContextPolicy.maxCharacters)
        #expect(out.unicodeScalars.allSatisfy { $0.value != 0xFFFD })
    }

    @Test("obvious secrets are redacted", arguments: [
        "ANTHROPIC_API_KEY=sk-ant-api03-abcdefghijklmnopqrstuvwxyz012345",
        "export OPENAI_API_KEY=\"sk-proj-ABCDEFGHIJKLMNOPQRSTUV1234\"",
        "token: ghp_0123456789abcdefghijABCDEFGHIJ",
        "\"password\": \"hunter2hunter2\"",
        "Authorization: Bearer abc.def.ghi-jklmnop",
        "aws_access_key_id = AKIAIOSFODNN7EXAMPLE",
        "aes = 3f2a9c0d1e4b5a6978c0d1e2f3a4b5c6d7e8f9a0b1c2d3e4",
        "-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAA\n-----END OPENSSH PRIVATE KEY-----",
    ])
    func secretsRedacted(_ line: String) {
        let out = ReferenceContextPolicy.redactSecrets(line)
        #expect(out.contains(ReferenceContextPolicy.redactionMarker), "not redacted: \(out)")
        for secret in ["sk-ant-api03-abcdef", "sk-proj-ABCDEF", "ghp_0123", "hunter2", "jklmnop",
                       "AKIAIOSFODNN7EXAMPLE", "3f2a9c0d1e4b", "b3BlbnNzaC1rZXktdjEAAAAA"] {
            #expect(!out.contains(secret))
        }
    }

    @Test("ordinary prose is untouched")
    func proseUntouched() {
        let prose = "Let's meet Tuesday at 3pm to review the password reset flow and token budget."
        #expect(ReferenceContextPolicy.redactSecrets(prose) == prose)
    }

    @Test("secrets are redacted inside the window too")
    func windowRedacts() {
        let text = "config:\nGROQ_API_KEY=gsk_abcdefghijklmnopqrstuvwxyz0123\nmore"
        let out = ReferenceContextPolicy.window(text: text, selection: NSRange(location: 0, length: 0))
        #expect(!out.contains("gsk_abcdefghij"))
    }
}

// MARK: - 2. Backtrack only undoes our own paste

@Suite("Backtrack guard")
struct BacktrackGuardTests {
    let id = UUID()

    var target: BacktrackTarget {
        BacktrackTarget(requestID: id, bundleID: "com.apple.Notes", processID: 42, pastedText: "Polished text.")
    }

    func now(
        secure: Bool = false,
        bundle: String? = "com.apple.Notes",
        pid: Int32? = 42,
        sameElement: Bool? = true,
        selection: Int? = 0,
        before: String? = "Polished text."
    ) -> BacktrackObservation {
        BacktrackObservation(
            secureInputActive: secure, frontmostBundleID: bundle, frontmostProcessID: pid,
            sameFocusedElement: sameElement, selectionLength: selection, textBeforeCaret: before
        )
    }

    @Test("same app, same field, our text right before the caret: undo and paste raw")
    func allowed() {
        #expect(BacktrackGuard.decide(requestID: id, target: target, now: now()) == .undoAndPasteRaw)
    }

    @Test func undoMustRemoveTheExactUTF16LengthBeforeRawPaste() {
        let text = "Hi 👋🏽"
        let paste = BacktrackTarget(requestID: id, bundleID: target.bundleID, processID: 42, pastedText: text)
        var start = now(before: text)
        start.caretOffset = 4 + text.utf16.count
        start.fieldLength = 9 + text.utf16.count
        var end = now(before: "")
        end.caretOffset = 4
        end.fieldLength = 9
        func decision(_ after: BacktrackObservation) -> BacktrackDecision {
            BacktrackGuard.confirmUndo(target: paste, before: start, after: after)
        }
        #expect(decision(end) == .undoAndPasteRaw)
        #expect(decision(start) == .copyRawOnly(.fieldEdited))
        var moved = end
        moved.fieldLength = start.fieldLength
        #expect(decision(moved) == .copyRawOnly(.fieldEdited))
        moved = end
        moved.caretOffset = 5
        #expect(decision(moved) == .copyRawOnly(.fieldEdited))
        moved = end
        moved.selectionLength = 2
        #expect(decision(moved) == .copyRawOnly(.fieldEdited))
        moved = end
        moved.caretOffset = nil
        #expect(decision(moved) == .copyRawOnly(.unverifiable))
    }

    @Test func refuseDelayedPasteIntoAnotherField() {
        #expect(BacktrackGuard.confirmUndo(target: target, before: now(), after: now(secure: true))
                == .copyRawOnly(.secureInputActive))
        #expect(BacktrackGuard.confirmUndo(target: target, before: now(), after: now(pid: 43))
                == .copyRawOnly(.applicationChanged))
        #expect(BacktrackGuard.confirmUndo(target: target, before: now(), after: now(sameElement: false))
                == .copyRawOnly(.focusChanged))
    }

    @Test("line-ending differences do not count as an edit")
    func lineEndings() {
        let t = BacktrackTarget(requestID: id, bundleID: "com.apple.Notes", processID: 42, pastedText: "a\nb")
        #expect(BacktrackGuard.decide(requestID: id, target: t, now: now(before: "a\r\nb")) == .undoAndPasteRaw)
    }

    @Test("refusals degrade to copy-only", arguments: [
        ("secure", BacktrackRefusal.secureInputActive),
        ("app", .applicationChanged),
        ("pid", .applicationChanged),
        ("focus", .focusChanged),
        ("focusUnknown", .unverifiable),
        ("valueUnknown", .unverifiable),
        ("typed", .fieldEdited),
        ("selected", .fieldEdited),
    ])
    func refused(_ scenario: String, _ expected: BacktrackRefusal) {
        let obs: BacktrackObservation
        switch scenario {
        case "secure": obs = now(secure: true)
        case "app": obs = now(bundle: "com.tinyspeck.slackmacgap")
        case "pid": obs = now(pid: 43)  // relaunched / second instance
        case "focus": obs = now(sameElement: false)
        case "focusUnknown": obs = now(sameElement: nil)
        case "valueUnknown": obs = now(before: nil)
        case "typed": obs = now(before: "ished text. ok")
        default: obs = now(selection: 5)
        }
        #expect(BacktrackGuard.decide(requestID: id, target: target, now: obs) == .copyRawOnly(expected))
    }

    @Test("no recorded paste (it went copy-only) means no ⌘Z")
    func noTarget() {
        #expect(BacktrackGuard.decide(requestID: id, target: nil, now: now()) == .copyRawOnly(.noRecordedPaste))
    }

    @Test("the last paste was a different dictation")
    func differentDictation() {
        #expect(BacktrackGuard.decide(requestID: UUID(), target: target, now: now()) == .copyRawOnly(.differentDictation))
    }
}

// MARK: - 3. A vanished microphone marks the capture incomplete

@Suite("Capture integrity")
struct CaptureIntegrityTests {

    @Test("no route trouble: complete")
    func complete() {
        #expect(CaptureIntegrity().verdict() == .complete)
    }

    @Test("device lost and never back: incomplete, not delivered as complete")
    func lostNeverBack() {
        var c = CaptureIntegrity()
        c.deviceLost(at: 10)
        #expect(c.isDeviceLost)
        #expect(c.verdict() == .incomplete(reason: .inputDeviceLost))
    }

    @Test("quick AirPods to built-in hop keeps the dictation")
    func quickHop() {
        var c = CaptureIntegrity()
        c.deviceLost(at: 10)
        c.deviceRecovered(at: 10.4)
        if case .recoveredWithGap(let s) = c.verdict() {
            #expect(abs(s - 0.4) < 0.0001)
        } else {
            Issue.record("expected recoveredWithGap, got \(c.verdict())")
        }
    }

    @Test("long gap: incomplete")
    func longGap() {
        var c = CaptureIntegrity()
        c.deviceLost(at: 10)
        c.deviceRecovered(at: 13)
        #expect(c.verdict() == .incomplete(reason: .gapTooLong))
    }

    @Test("repeated loss notifications keep the first timestamp")
    func repeatedLoss() {
        var c = CaptureIntegrity()
        c.deviceLost(at: 10)
        c.deviceLost(at: 11.4)
        c.deviceRecovered(at: 11.6)
        #expect(c.verdict() == .incomplete(reason: .gapTooLong))
    }

    @Test("recovery with no prior loss is a no-op")
    func recoverWithoutLoss() {
        var c = CaptureIntegrity()
        c.deviceRecovered(at: 5)
        #expect(c.verdict() == .complete)
    }
}
