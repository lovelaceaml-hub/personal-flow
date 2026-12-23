import Foundation
import Testing
@testable import PersonalFlowContracts

/// One vault kept in memory, read and written the way GitHub serves a gist.
private final class FakeGist: CloudHTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var content: String

    init(_ snapshot: SyncSnapshot, key: String) throws {
        content = String(decoding: try EncryptedGistSync.encrypt(snapshot, keyBase64: key), as: UTF8.self)
    }

    var data: Data { lock.withLock { Data(content.utf8) } }

    func write(_ snapshot: SyncSnapshot, key: String) throws {
        let next = String(decoding: try EncryptedGistSync.encrypt(snapshot, keyBase64: key), as: UTF8.self)
        lock.withLock { content = next }
    }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        struct Body: Codable {
            struct File: Codable { let content: String }
            let files: [String: File]
        }
        if request.httpMethod == "PATCH" {
            let sent = try JSONDecoder().decode(Body.self, from: request.httpBody ?? Data())
            lock.withLock { content = sent.files[EncryptedGistSync.vaultFilename]?.content ?? "" }
            return HTTPResponse(statusCode: 200, data: Data("{}".utf8))
        }
        let current = lock.withLock { content }
        return HTTPResponse(statusCode: 200, data: try JSONEncoder().encode(
            Body(files: [EncryptedGistSync.vaultFilename: .init(content: current)])))
    }
}

@Suite("Deletions reach every device")
struct DeletionSyncTests {
    private let key = EncryptedGistSync.generateAESKeyBase64()
    private var config: CloudConfig { CloudConfig(githubToken: "t", gistID: "g", gistAESKeyBase64: key) }

    private func withTwoDatabases(_ body: (FlowDatabase, FlowDatabase) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pf-two-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(try FlowDatabase(rootDirectory: root.appendingPathComponent("a")),
                       try FlowDatabase(rootDirectory: root.appendingPathComponent("b")))
    }

    /// Row 0 is the oldest.
    private func rows(_ count: Int) -> [HistoryItem] {
        let start = Date(timeIntervalSinceNow: -5 * 86400)
        return (0..<count).map { index in
            let made = start.addingTimeInterval(Double(index) * 60)
            return HistoryItem(id: "\(index)", source: .macDictation, state: .delivered, rawText: "words \(index)",
                               deliveredText: "words \(index)", createdAt: made, updatedAt: made)
        }
    }

    @Test("Deleting a row older than the newest 200 removes its words on the other device")
    func oldRowDeletion() async throws {
        try await withTwoDatabases { a, b in
            for row in rows(250) { try a.upsertHistory(row); try b.upsertHistory(row) }
            let gist = try FakeGist(SyncSnapshot(), key: key)
            let sync = EncryptedGistSync(transport: gist)
            try await sync.syncNow(database: a, config: config)
            try await sync.syncNow(database: b, config: config)

            try a.softDeleteHistory(id: "0")
            try await sync.syncNow(database: a, config: config)
            try await sync.syncNow(database: b, config: config)

            let gone = try #require(b.historyItem(id: "0"))
            #expect(gone.deletedAt != nil)
            #expect((gone.rawText + gone.deliveredText).isEmpty)
            #expect(b.listHistory(limit: 500).count == 249)
            let vault = try EncryptedGistSync.decrypt(gist.data, keyBase64: key).recentHistory
            #expect(vault.filter { $0.deletedAt == nil }.count == 200)
            #expect(vault.filter { $0.deletedAt != nil }.map(\.id) == ["0"])
        }
    }

    @Test("Markers do not use up the 200 places kept for live rows, and expired ones are dropped")
    func markersAreNotCounted() async throws {
        try await withTwoDatabases { a, _ in
            for row in rows(240) { try a.upsertHistory(row) }
            for id in 210..<240 { try a.softDeleteHistory(id: "\(id)") }
            let expired = Date(timeIntervalSinceNow: -31 * 86400)
            try a.upsertHistory(HistoryItem(id: "expired", source: .macDictation, state: .delivered, createdAt: expired, deletedAt: expired))
            let gist = try FakeGist(SyncSnapshot(), key: key)
            let merged = try await EncryptedGistSync(transport: gist).syncNow(database: a, config: config)
            #expect(merged.recentHistory.filter { $0.deletedAt == nil }.count == 200)
            #expect(merged.recentHistory.filter { $0.deletedAt != nil }.count == 30)
        }
    }

    /// Released versions keep the newest 200 rows of any kind, so they can write a vault that has
    /// lost an old marker and still holds the live row.
    @Test("A vault written by a released version cannot bring deleted words back")
    func releasedVersionVault() async throws {
        try await withTwoDatabases { a, b in
            let all = rows(250)
            for row in all { try a.upsertHistory(row); try b.upsertHistory(row) }
            try a.softDeleteHistory(id: "0")
            let gist = try FakeGist(SyncSnapshot(recentHistory: [all[0]] + all.suffix(199)), key: key)
            let sync = EncryptedGistSync(transport: gist)
            try await sync.syncNow(database: a, config: config)
            #expect(a.historyItem(id: "0")?.deletedAt != nil)
            try await sync.syncNow(database: b, config: config)
            #expect(b.historyItem(id: "0")?.deletedAt != nil)

            // The same vault cut again by a released version: the marker returns with the next sync.
            let cut = try EncryptedGistSync.decrypt(gist.data, keyBase64: key).recentHistory
                .sorted { $0.createdAt > $1.createdAt }.prefix(200)
            try gist.write(SyncSnapshot(recentHistory: Array(cut)), key: key)
            let merged = try await sync.syncNow(database: a, config: config)
            #expect(merged.recentHistory.first { $0.id == "0" }?.deletedAt != nil)
        }
    }
}
