import Foundation
import XCTest
@testable import PersonalFlowCore

final class V2MacHotkeyTests: XCTestCase {
    func testDefaultBindingsAreFnAndRightOption() {
        let b = HotkeyBindings.default
        XCTAssertEqual(b.dictate, .fnGlobe)
        XCTAssertNil(b.dictateMouseButton)
        XCTAssertEqual(b.commandAndPaste, .rightOption)
        XCTAssertTrue(b.dictate.matchesKeyCode(KeyCodes.fnGlobe))
        XCTAssertTrue(b.dictate.matchesKeyCode(KeyCodes.fnGlobeAppleSilicon))
    }

    func testBindingsDecodeLegacyJsonAndRoundTripMouseButton() throws {
        let legacy = Data(#"{"cancelKeyCode":53,"dictate":{"fnGlobe":{}},"commandAndPaste":{"rightOption":{}}}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(HotkeyBindings.self, from: legacy)
        XCTAssertEqual(decodedLegacy.dictate, .fnGlobe)
        XCTAssertNil(decodedLegacy.dictateMouseButton)

        let withMouse = HotkeyBindings(dictate: .fnGlobe, dictateMouseButton: 2)
        let encoded = try JSONEncoder().encode(withMouse)
        let decoded = try JSONDecoder().decode(HotkeyBindings.self, from: encoded)
        XCTAssertEqual(decoded, withMouse)
        XCTAssertEqual(TriggerBinding.mouseButton(2).displayName, "Middle Mouse Button")
    }

    func testAPasteCanBeTakenBackOnceWithinFourSeconds() {
        var tracker = BacktrackWindow(window: 4.0)
        let id = UUID()
        XCTAssertFalse(tracker.take(requestID: id, at: 9.0))
        tracker.pasted(requestID: id, at: 10.0)
        XCTAssertFalse(tracker.take(requestID: UUID(), at: 11.0))
        XCTAssertTrue(tracker.take(requestID: id, at: 12.5))
        XCTAssertFalse(tracker.take(requestID: id, at: 13.0))
        tracker.pasted(requestID: id, at: 20.0)
        XCTAssertFalse(tracker.take(requestID: id, at: 24.1))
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
            polished: true
        )
        _ = sm.handle(.responseReceived(requestID: fixedID, response: resp, at: 101.0))

        sm.handle(.pasted(requestID: fixedID, at: 101.0))

        // The dictation just landed, so Paste Last swaps it for the spoken words. It once pasted a second copy.
        XCTAssertEqual(sm.handle(.pasteLastRequested(at: 103.0)),
                       [.replaceWithRaw(requestID: fixedID, rawText: "um polished text")])
        // Taken back once. The next one pastes again, and that paste can be taken back too.
        XCTAssertEqual(sm.handle(.pasteLastRequested(at: 104.0)), [.pasteAgain(requestID: fixedID, text: "Polished text.")])
        sm.handle(.pasted(requestID: fixedID, at: 104.0))
        XCTAssertEqual(sm.handle(.pasteLastRequested(at: 106.0)),
                       [.replaceWithRaw(requestID: fixedID, rawText: "um polished text")])
    }

    /// "bullet point milk" becomes a list without any writing service, and the spoken words can still be had back.
    func testWordsLaidOutOnTheDeviceCanBeTakenBack() {
        let id = UUID()
        var sm = DictationStateMachine(makeRequestID: { id })
        sm.restoreLast(.init(requestID: id, text: "- Milk", rawText: "bullet point milk", polished: false))
        sm.handle(.pasted(requestID: id, at: 1))
        XCTAssertEqual(sm.handle(.pasteLastRequested(at: 2)), [.replaceWithRaw(requestID: id, rawText: "bullet point milk")])
    }

    func testThePasteIsFoundBeforeTheCursor() {
        XCTAssertTrue(BacktrackGuard.holds("one\ntwo", before: 10, in: "🙂 one\rtwo and"))
        XCTAssertFalse(BacktrackGuard.holds("one", before: 2, in: "one"))
        XCTAssertFalse(BacktrackGuard.holds("one", before: 3, in: "two"))
        XCTAssertFalse(BacktrackGuard.holds("one", before: 9, in: "one"))
        XCTAssertFalse(BacktrackGuard.holds("", before: 0, in: "one"))
    }

    /// Text that went to the clipboard or into a note is not in the app, so there is nothing to take back.
    func testPasteLastPastesWhenTheDictationWasOnlyCopiedOrIsOld() {
        let id = UUID()
        var sm = DictationStateMachine(makeRequestID: { id })
        sm.restoreLast(.init(requestID: id, text: "Polished text.", rawText: "um polished text", polished: true))
        let again = [DictationEffect.pasteAgain(requestID: id, text: "Polished text.")]
        XCTAssertEqual(sm.handle(.pasteLastRequested(at: 1)), again)
        XCTAssertEqual(sm.handle(.pasteLastRequested(at: 2)), again)
        sm.handle(.pasted(requestID: UUID(), at: 2))
        XCTAssertEqual(sm.handle(.pasteLastRequested(at: 3)), again)
        sm.handle(.pasted(requestID: id, at: 3))
        XCTAssertEqual(sm.handle(.pasteLastRequested(at: 7.5)), again)
    }
}
