import Foundation
import XCTest
@testable import PersonalFlowCore

final class V2MacHotkeyTests: XCTestCase {
    func testDefaultBindingsAreFnAndRightOption() {
        let b = HotkeyBindings.default
        XCTAssertEqual(b.dictate, .fnGlobe)
        XCTAssertEqual(b.commandAndPaste, .rightOption)
        XCTAssertTrue(b.dictate.matchesKeyCode(KeyCodes.fnGlobe))
        XCTAssertTrue(b.dictate.matchesKeyCode(KeyCodes.fnGlobeAppleSilicon))
    }

    func testBacktrackWindowFiresOnSecondPasteWithinFourSeconds() {
        var tracker = BacktrackWindow(window: 4.0)
        let id = UUID()
        XCTAssertFalse(tracker.recordPaste(requestID: id, at: 10.0))
        XCTAssertTrue(tracker.recordPaste(requestID: id, at: 12.5))
        // Third tap must start fresh
        XCTAssertFalse(tracker.recordPaste(requestID: id, at: 13.0))
    }

    func testTwentyMinuteCapAndBacktrackEffect() {
        let fixedID = UUID()
        var sm = DictationStateMachine(
            timing: .init(holdThreshold: 0.22, tapWindow: 0.36, maxRecordingSeconds: 1200),
            permissions: PermissionState(microphoneGranted: true, accessibilityGranted: true),
            makeRequestID: { fixedID }
        )
        XCTAssertEqual(sm.timing.maxRecordingSeconds, 1200)

        let effects = sm.handle(.hotkeyDown(at: 100.0))
        XCTAssertTrue(effects.contains(.armMaxDuration(requestID: fixedID, deadline: 1300.0)))

        _ = sm.handle(.hotkeyUp(at: 100.5))
        _ = sm.handle(.audioReady(requestID: fixedID, at: 100.6))
        let resp = DictateResponse(
            requestID: fixedID,
            text: "Polished text.",
            rawText: "um polished text",
            polished: true,
            polishSkippedReason: nil,
            asrModel: "gpt-4o-transcribe",
            polishModel: "claude-haiku-4-5",
            timingsMS: .init(queueWait: 0, asr: 400, vocab: 0, polish: 200, total: 600),
            historyID: 1
        )
        _ = sm.handle(.responseReceived(requestID: fixedID, response: resp, at: 101.0))

        // First Paste-Last -> .paste
        let firstPaste = sm.handle(.pasteLastRequested(at: 102.0))
        XCTAssertEqual(firstPaste, [.paste(requestID: fixedID, text: "Polished text.", polished: true)])

        // Second Paste-Last within 4s -> .replaceWithRaw
        let backtrack = sm.handle(.pasteLastRequested(at: 104.0))
        XCTAssertEqual(backtrack, [.replaceWithRaw(requestID: fixedID, rawText: "um polished text", previousLength: 14)])
    }
}
