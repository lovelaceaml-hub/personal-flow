import Foundation
import XCTest
@testable import AppCore

final class SmokeAckPolicyTests: XCTestCase {
    func testEmptyAckIsFalse() {
        let now = Date()
        XCTAssertFalse(SmokeAckPolicy.ackMatches(ackNonce: "", ackedAt: now, now: now, history: ["newest"]))
    }

    func testNilAckIsFalse() {
        let now = Date()
        XCTAssertFalse(SmokeAckPolicy.ackMatches(ackNonce: nil, ackedAt: now, now: now, history: ["newest"]))
    }

    func testNewestNonceMatches() {
        let now = Date()
        XCTAssertTrue(SmokeAckPolicy.ackMatches(ackNonce: "newest", ackedAt: now, now: now, history: ["older", "newest"]))
    }

    func testOlderNonceStillInHistoryMatches() {
        let now = Date()
        XCTAssertTrue(SmokeAckPolicy.ackMatches(ackNonce: "older", ackedAt: now, now: now, history: ["older", "newest"]))
    }

    func testNonceOutsideHistoryDoesNotMatch() {
        let now = Date()
        XCTAssertFalse(SmokeAckPolicy.ackMatches(ackNonce: "other", ackedAt: now, now: now, history: ["older", "newest"]))
    }

    func testAckOlderThan24HoursIsFalse() {
        let now = Date()
        let ackedAt = now.addingTimeInterval(-SmokeAckPolicy.maxAckAge - 1)
        XCTAssertFalse(SmokeAckPolicy.ackMatches(ackNonce: "newest", ackedAt: ackedAt, now: now, history: ["newest"]))
    }

    func testAckWithNilDateIsFalse() {
        let now = Date()
        XCTAssertFalse(SmokeAckPolicy.ackMatches(ackNonce: "newest", ackedAt: nil, now: now, history: ["newest"]))
    }

    func testAckExactly23HoursIsTrue() {
        let now = Date()
        let ackedAt = now.addingTimeInterval(-23 * 60 * 60)
        XCTAssertTrue(SmokeAckPolicy.ackMatches(ackNonce: "newest", ackedAt: ackedAt, now: now, history: ["newest"]))
    }

    func testAppendingIgnoresEmptyNonceAndDuplicate() {
        let history = ["first", "second"]
        XCTAssertEqual(SmokeAckPolicy.appending("", to: history), history)
        XCTAssertEqual(SmokeAckPolicy.appending("first", to: history), history)
    }

    func testAppendingTwentyFiveDistinctNoncesKeepsNewestTwenty() {
        let history = (1...25).reduce(into: [String]()) { history, index in
            history = SmokeAckPolicy.appending("nonce-\(index)", to: history)
        }

        XCTAssertEqual(history.count, SmokeAckPolicy.historyLimit)
        XCTAssertEqual(history, (6...25).map { "nonce-\($0)" })
        XCTAssertEqual(history.last, "nonce-25")
    }
}
