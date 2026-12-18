import Foundation
import XCTest
@testable import PersonalFlowContracts

final class MeetingIntelligenceTests: XCTestCase {
    func testNegationQuestionsSpeculationAndSentenceCitations() {
        let segment = MeetingSegment(start: 3, end: 45, text: "It is not approved. We have not agreed to launch. Are we approved? Are we approved. Maybe we agreed to launch. We agreed to ship Friday. I will send the notes.")
        let record = MeetingRecord(title: "Planning", segments: [segment])
        let insights = MeetingIntelligence.summarize(record).insights
        XCTAssertEqual(insights.filter { $0.kind == .decision }.map(\.text), ["We agreed to ship Friday."])
        XCTAssertEqual(insights.filter { $0.kind == .action }.map(\.text), ["I will send the notes."])
        XCTAssertTrue(insights.allSatisfy { $0.segmentIDs == [segment.id] })
    }

    func testCrossMeetingDateAndTopicQueries() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 17))!
        let old = calendar.date(byAdding: .day, value: -14, to: now)!
        let records = [
            MeetingRecord(title: "Launch", startedAt: now, segments: [MeetingSegment(start: 1, end: 2, text: "We agreed to ship Friday. I will send the notes.")]),
            MeetingRecord(title: "Budget", startedAt: old, segments: [MeetingSegment(start: 2, end: 4, text: "I will review the budget.")])
        ]
        let actions = MeetingIntelligence.answer("Show this week’s action items", in: records, now: now, calendar: calendar)
        XCTAssertTrue(actions.hasEvidence)
        XCTAssertTrue(actions.text.contains("send the notes"))
        XCTAssertFalse(actions.text.contains("budget"))
        let decisions = MeetingIntelligence.answer("What did we decide?", in: records, now: now, calendar: calendar)
        XCTAssertTrue(decisions.text.contains("ship Friday"))
        XCTAssertFalse(decisions.usedProvider)
    }

    func testProviderWithoutKeysUsesLocalWithoutNetwork() async throws {
        let record = MeetingRecord(title: "Planning", segments: [MeetingSegment(start: 0, end: 1, text: "We agreed to launch.")])
        let summary = try await MeetingIntelligence.summarizeWithProvider(record, config: CloudConfig())
        let answer = try await MeetingIntelligence.answerWithProvider("What did we decide?", in: [record], config: CloudConfig())
        XCTAssertFalse(summary.usedProvider)
        XCTAssertFalse(answer.usedProvider)
        XCTAssertTrue(answer.hasEvidence)
    }
}
