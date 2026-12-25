import Foundation
import XCTest
@testable import PersonalFlowContracts

final class MeetingArchiveTests: XCTestCase {
    func testProfileIsolationSearchDeletionAndEvidence() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = MeetingArchive(directory: root, profileID: UUID())
        let second = MeetingArchive(directory: root, profileID: UUID())
        let segment = MeetingSegment(start: 12, end: 18, speaker: "Sam", text: "We agreed to launch Friday.")
        let record = MeetingRecord(title: "Launch", segments: [segment])
        try await first.save(record)
        let isolated = try await second.records()
        XCTAssertTrue(isolated.isEmpty)
        let summary = MeetingIntelligence.summarize(record)
        XCTAssertEqual(summary.insights.first?.kind, .decision)
        let records = AskRecords(meetings: [record], notes: [], dictations: [])
        XCTAssertEqual(RecordFinder.passages(for: "When is launch Friday?", in: records).first?.source.passage, segment.id)
        XCTAssertTrue(RecordFinder.passages(for: "Zebras?", in: records).isEmpty)
        try await first.delete(record.id)
        let deleted = try await first.record(record.id)
        XCTAssertNil(deleted)
    }
}
