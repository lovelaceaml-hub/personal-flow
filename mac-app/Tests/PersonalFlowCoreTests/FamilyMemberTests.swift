import Foundation
import Testing
@testable import PersonalFlowCore

@Suite("Family members")
struct FamilyMemberTests {
    @Test("The list gives the names, the service the usage, and each shows even without the other")
    func merging() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pf-family-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let alone = FamilyMember.Usage(id: "00000001", paired: true, limit: 5_000_000, spent: 1_234_567)
        #expect(try FamilyMember.all(in: folder, usage: []).isEmpty)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("phones"), withIntermediateDirectories: true)
        try Data(#"{"team":"x","phones":[{"id":"0000000a","name":"Robin","device":"x"},{"id":"0000000b","name":"Kim","device":"y"}]}"#.utf8)
            .write(to: folder.appendingPathComponent("phones.json"))
        try Data(#"{"expires_at":"2031-01-08T12:00:00Z","build":"46"}"#.utf8).write(to: folder.appendingPathComponent("phones/0000000a.json"))
        let paused = FamilyMember.Usage(id: "0000000a", paired: true, limit: 0, spent: 0)
        let all = try FamilyMember.all(in: folder, usage: [alone, paused])
        #expect(all.map(\.name) == ["Robin", "Kim", "Family phone"])
        let now = try Date("2031-01-02T12:00:00Z", strategy: .iso8601)
        #expect(all[0].line(now: now).hasPrefix("Works until ") && all[0].line(now: now).hasSuffix(" · Paused"))
        #expect(all[1].line(now: now) == "App not installed yet · Needs a code")
        #expect(all[2].line(now: now) == "App not updated from this Mac · $1.23 of $5.00 this month")
        // A damaged list is an error, not an empty family.
        try Data("{".utf8).write(to: folder.appendingPathComponent("phones.json"))
        #expect(throws: (any Error).self) { try FamilyMember.all(in: folder, usage: []) }
    }

    @Test("The new phone's id is read from the installer's last line")
    func added() {
        #expect(FamilyMember.added(in: "Installed.\nFamily phone 0a1b2c3d\n") == "0a1b2c3d")
        #expect(FamilyMember.added(in: "No new iPhone is in reach.") == nil)
    }
}
