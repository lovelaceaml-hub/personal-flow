import Foundation
import XCTest
@testable import PersonalFlowCore

final class MeetingShareStoreTests: XCTestCase {
    func testExplicitGrantSearchAndRevocation() throws {
        let folder = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = MeetingShareStore(directory: folder)
        let meeting = SharedMeeting(id: UUID(), title: "Planning", startedAt: Date(), transcript: "Review budget")
        XCTAssertTrue(try store.list().isEmpty)
        try store.grant(meeting)
        XCTAssertEqual(try store.search("budget").map(\.id), [meeting.id])
        XCTAssertNil(try store.read(UUID()))
        try store.revoke(meeting.id)
        XCTAssertNil(try store.read(meeting.id))
    }

    func testSymlinkSnapshotIsRejected() throws {
        let folder = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = UUID()
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent(id.uuidString + ".json"),
                                                   withDestinationURL: URL(fileURLWithPath: "/dev/null"))
        XCTAssertThrowsError(try MeetingShareStore(directory: folder).read(id))
    }

    func testCorruptOrphanCanStillBeRevoked() throws {
        let folder = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = UUID()
        try Data("invalid".utf8).write(to: folder.appendingPathComponent(id.uuidString + ".json"))
        let store = MeetingShareStore(directory: folder)
        XCTAssertEqual(try store.sharedIDs(), [id])
        XCTAssertThrowsError(try store.read(id))
        try store.revoke(id)
        XCTAssertTrue(try store.sharedIDs().isEmpty)
    }

    func testNoticeTimingAndOccurrenceDeduplication() {
        let policy = MeetingAlertPolicy()
        let now = Date(timeIntervalSince1970: 1_000_000)
        let later = now.addingTimeInterval(15 * 60)
        let soon = now.addingTimeInterval(5 * 60)
        XCTAssertTrue(policy.isUpcoming(start: later, now: now))
        XCTAssertFalse(policy.shouldNotify(start: later, now: now, notified: false))
        XCTAssertTrue(policy.shouldNotify(start: soon, now: now, notified: false))
        XCTAssertFalse(policy.shouldNotify(start: soon, now: now, notified: true))
        XCTAssertFalse(policy.shouldNotify(start: now, now: now, notified: false))
        XCTAssertNotEqual(policy.occurrenceKey(eventID: "recurring", start: soon),
                          policy.occurrenceKey(eventID: "recurring", start: later))
    }
}
