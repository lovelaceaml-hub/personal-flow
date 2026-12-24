import PersonalFlowContracts
import XCTest
@testable import PersonalFlowCore

final class HubAttentionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testNothingIsListedWhenAllIsWell() {
        XCTAssertEqual(HubAttention.items(.init(), now: now), [])
    }

    func testOneWaitingRecordingOffersRetryAndSeveralAreShown() {
        var state = HubAttention.State()
        let failed = HistoryItem(source: .macDictation, state: .failedRetryable, audioRelPath: "a.wav", errorCode: "network_unreachable")
        state.waiting = [failed]
        XCTAssertEqual(HubAttention.items(state, now: now).map(\.fix), [.retry(failed.id)])
        XCTAssertEqual(HubAttention.items(state, now: now).first?.button, "Retry")

        state.waiting = [HistoryItem(source: .macDictation, state: .insertionUncertain, deliveredText: "Sample")]
        XCTAssertEqual(HubAttention.items(state, now: now).map(\.fix), [.showRecordings])

        state.waiting = [failed, HistoryItem(source: .macDictation, state: .failedRetryable, audioRelPath: "b.wav")]
        XCTAssertEqual(HubAttention.items(state, now: now).map(\.text), ["2 recordings need attention."])
    }

    func testPausedHotkeysAreListedOnceAndReplaceTheOfferToPause() {
        var state = HubAttention.State()
        state.otherDictationAppRunning = true
        XCTAssertEqual(HubAttention.items(state, now: now).map(\.fix), [.pauseHotkeys])
        state.hotkeysPaused = true
        XCTAssertEqual(HubAttention.items(state, now: now).map(\.fix), [.resumeHotkeys])
    }

    func testKeysGlobeSyncAndRenewalEachHaveTheirFix() {
        var state = HubAttention.State()
        state.canTranscribe = false
        state.globeOpensEmoji = true
        state.syncError = "Sync did not finish."
        state.iPhoneAppExpires = now.addingTimeInterval(3600)
        XCTAssertEqual(HubAttention.items(state, now: now).map(\.fix), [.providers, .globeKey, .sync, .devices])

        state = .init()
        state.iPhoneAppExpires = now.addingTimeInterval(72 * 3600)
        XCTAssertEqual(HubAttention.items(state, now: now), [])
        state.iPhoneAppExpires = now.addingTimeInterval(-60)
        XCTAssertEqual(HubAttention.items(state, now: now).map(\.text), ["The iPhone app needs renewing."])
    }

    func testStatusLineSaysTheStateAndTheAgeOfTheLastSync() {
        let saved = ISO8601DateFormatter().string(from: now.addingTimeInterval(-10))
        func line(paused: Bool = false, attention: Bool = false, syncs: Bool = true, syncing: Bool = false,
                  failed: Bool = false, last: String) -> String {
            HubAttention.statusLine(paused: paused, needsAttention: attention, syncs: syncs, isSyncing: syncing,
                                    syncFailed: failed, lastSync: last, now: now)
        }
        XCTAssertEqual(line(last: saved), "Ready · synced just now")
        XCTAssertEqual(line(attention: true, last: saved), "Needs attention · synced just now")
        XCTAssertEqual(line(paused: true, attention: true, last: saved), "Paused · synced just now")
        XCTAssertEqual(line(syncs: false, last: saved), "Ready")
        XCTAssertEqual(line(syncing: true, last: saved), "Ready · syncing")
        XCTAssertEqual(line(failed: true, last: saved), "Ready · sync did not finish")
        XCTAssertEqual(line(last: "Never"), "Ready · not synced yet")
    }
}
