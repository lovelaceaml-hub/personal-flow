import Foundation
import SQLite3
import Testing
@testable import PersonalFlowContracts

struct TransferRetentionTests {
    private func seed(_ db: FlowDatabase, id: String, audio: Bool = true, days: Int = 60) throws {
        let date = Date().addingTimeInterval(-Double(days) * 86400)
        let file = db.recordingsDirectory.appendingPathComponent(id + ".wav")
        if audio {
            try Data("fixture".utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        }
        try db.upsertHistory(HistoryItem(
            id: id, source: .macDictation, state: .delivered,
            audioRelPath: audio ? file.lastPathComponent : nil, createdAt: date, updatedAt: date
        ))
    }

    private func markExistingRows(_ db: FlowDatabase) throws {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        try #require(sqlite3_open(db.databaseURL.path, &handle) == SQLITE_OK)
        let sql = """
            CREATE TABLE pf_transfer_keep (id TEXT PRIMARY KEY);
            INSERT INTO pf_transfer_keep SELECT id FROM history_items;
            """
        try #require(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
    }

    @Test func repeatedStartupProtectsOnlyTransferredRowsAndAudio() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try FlowDatabase(rootDirectory: root)
        for i in 0..<87 { try seed(db, id: "sample-\(i)", audio: i < 29) }
        try markExistingRows(db)
        try seed(db, id: "later")
        try seed(db, id: "middle", days: 20)
        let reopened = try FlowDatabase(rootDirectory: root)
        for _ in 0..<2 { try reopened.runRetentionSweep() }
        let items = db.listHistory()
        #expect(items.count == 88)
        #expect(items.allSatisfy { !$0.pinned })
        #expect(db.historyItem(id: "later") == nil)
        let middle = try #require(db.historyItem(id: "middle"))
        #expect(middle.audioRelPath == nil)
        let files = try FileManager.default.contentsOfDirectory(atPath: db.recordingsDirectory.path)
        let expected = Set((0..<29).map { "sample-\($0).wav" })
        #expect(Set(files) == expected)
        #expect(Set(items.compactMap(\.audioRelPath)) == expected)
    }

    @Test func markerIsLocalAndDoesNotBlockSyncOrExplicitDeletion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try FlowDatabase(rootDirectory: root.appendingPathComponent("transfer"))
        let peer = try FlowDatabase(rootDirectory: root.appendingPathComponent("ordinary"))
        try seed(db, id: "local")
        try seed(db, id: "remote")
        try markExistingRows(db)
        try seed(peer, id: "local")
        try peer.runRetentionSweep()
        #expect(peer.historyItem(id: "local") == nil)
        #expect(!FileManager.default.fileExists(atPath: peer.recordingsDirectory.appendingPathComponent("local.wav").path))

        var edit = try #require(db.historyItem(id: "remote"))
        edit.audioRelPath = nil
        edit.updatedAt = Date().addingTimeInterval(-60)
        try db.upsertHistory(edit, onlyIfNewer: true)
        try db.runRetentionSweep()
        #expect(db.historyItem(id: "remote")?.audioRelPath == "remote.wav")
        try db.softDeleteHistory(id: "local")
        #expect(!FileManager.default.fileExists(atPath: db.recordingsDirectory.appendingPathComponent("local.wav").path))
        edit.updatedAt = Date()
        edit.deletedAt = edit.updatedAt
        try db.upsertHistory(edit, onlyIfNewer: true)
        try db.runRetentionSweep()
        #expect(db.listHistory().isEmpty)
        #expect(db.listHistory(includeDeleted: true).count == 2)
        #expect(try FileManager.default.contentsOfDirectory(atPath: db.recordingsDirectory.path).isEmpty)
        try db.runRetentionSweep(historyDays: 0)
        #expect(db.listHistory(includeDeleted: true).isEmpty)
    }
}
