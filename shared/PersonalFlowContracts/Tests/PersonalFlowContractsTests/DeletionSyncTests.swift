import Foundation
import Testing
@testable import PersonalFlowContracts

/// One vault kept in memory, read and written the way GitHub serves a gist.
final class FakeGist: CloudHTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var content: String
    private var patches = 0
    /// How often the library was sent.
    var uploads: Int { lock.withLock { patches } }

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
            lock.withLock {
                content = sent.files[EncryptedGistSync.vaultFilename]?.content ?? ""
                patches += 1
            }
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

    @Test("A recording found without its record is not sent again by itself before the first sync that works")
    func foundRecordingWaitsForSync() async throws {
        try await withTwoDatabases { restored, other in
            try other.upsertHistory(HistoryItem(id: "real", source: .macDictation, state: .delivered, deliveredText: "Bring the blue boxes."))
            let gist = try FakeGist(EncryptedGistSync().exportLocalSnapshot(from: other), key: key)
            for id in ["real", "unknown"] {
                try testWAV(seconds: 2, finished: false).write(to: restored.recordingsDirectory.appendingPathComponent("\(id).wav"))
            }
            try restored.recoverInterruptedRecordings(grace: 0)
            try restored.upsertHistory(HistoryItem(id: "offline", source: .iPhoneKeyboard, state: .failedRetryable, audioRelPath: "o.wav", errorCode: "network_unreachable"))
            func coordinator(_ config: CloudConfig) -> DictationCoordinator {
                DictationCoordinator(database: restored, vault: KeychainVault(readOnly: config), transport: gist)
            }
            // Without sync there is nobody to wait for.
            #expect(Set(coordinator(CloudConfig()).automaticRetryItems().map(\.id)) == ["real", "unknown", "offline"])
            // A sync from before the restore does not count.
            try restored.setSettings(["last_sync_at": ISO8601DateFormatter().string(from: Date(timeIntervalSinceNow: -60))])
            let syncing = coordinator(config)
            #expect(syncing.automaticRetryItems().map(\.id) == ["offline"])
            syncing.triggerBackgroundSync()
            while syncing.isSyncing { try await Task.sleep(for: .milliseconds(5)) }
            #expect(syncing.lastSyncError == nil)
            #expect(syncing.automaticRetryItems().map(\.id) == ["unknown"])
            #expect(restored.historyItem(id: "real")?.deliveredText == "Bring the blue boxes.")
        }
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

    /// Saves every row in one step, as a sync does.
    private func fill(_ databases: FlowDatabase..., with items: [HistoryItem]) throws {
        for database in databases { try database.importSnapshot(SyncSnapshot(recentHistory: items)) }
    }

    @Test("Deleting a row older than the newest 200 removes its words on the other device")
    func oldRowDeletion() async throws {
        try await withTwoDatabases { a, b in
            try fill(a, b, with: rows(250))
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
            try fill(a, with: rows(240))
            for id in 210..<240 { try a.softDeleteHistory(id: "\(id)") }
            let expired = Date(timeIntervalSinceNow: -31 * 86400)
            try a.upsertHistory(HistoryItem(id: "expired", source: .macDictation, state: .delivered, createdAt: expired, deletedAt: expired))
            let gist = try FakeGist(SyncSnapshot(), key: key)
            let merged = try await EncryptedGistSync(transport: gist).syncNow(database: a, config: config)
            #expect(merged.recentHistory.filter { $0.deletedAt == nil }.count == 200)
            #expect(merged.recentHistory.filter { $0.deletedAt != nil }.count == 30)
        }
    }

    @Test("A deletion made on the other device removes the recording here during the same sync")
    func deletionTakesAudio() async throws {
        try await withTwoDatabases { a, b in
            for row in rows(2) { try a.upsertHistory(row); try b.upsertHistory(row) }
            for id in ["0", "1"] {
                try testWAV(seconds: 1).write(to: b.recordingsDirectory.appendingPathComponent("\(id).wav"))
                var row = try #require(b.historyItem(id: id))
                row.audioRelPath = "\(id).wav"
                try b.upsertHistory(row)
            }
            try a.softDeleteHistory(id: "0")
            let sync = EncryptedGistSync(transport: try FakeGist(SyncSnapshot(), key: key))
            try await sync.syncNow(database: a, config: config)
            try await sync.syncNow(database: b, config: config)
            let left = try FileManager.default.contentsOfDirectory(atPath: b.recordingsDirectory.path)
            #expect(left == ["1.wav"])
            #expect(b.historyItem(id: "0")?.audioRelPath == nil)
        }
    }

    /// Released versions keep the newest 200 rows of any kind, so they can write a vault that has
    /// lost an old marker and still holds the live row.
    @Test("A vault written by a released version cannot bring deleted words back")
    func releasedVersionVault() async throws {
        try await withTwoDatabases { a, b in
            let all = rows(250)
            try fill(a, b, with: all)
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

@Suite("Retention while an app stays open")
@MainActor
struct DailyRetentionTests {
    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var date = Date()
        var now: Date {
            get { lock.withLock { date } }
            set { lock.withLock { date = newValue } }
        }
    }

    private func withCoordinator(_ body: (DictationCoordinator, FlowDatabase) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pf-daily-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try FlowDatabase(rootDirectory: root)
        let transport = ScriptedTransport { _ in HTTPResponse(statusCode: 500, data: Data()) }
        let vault = KeychainVault(backend: FlakyKeychain(), accessGroup: nil)
        try await body(DictationCoordinator(database: database, vault: vault, transport: transport), database)
    }

    private func addOldAudio(_ id: String, to database: FlowDatabase) throws -> URL {
        let url = database.recordingsDirectory.appendingPathComponent("\(id).wav")
        try testWAV(seconds: 1).write(to: url)
        try database.upsertHistory(HistoryItem(id: id, source: .macDictation, state: .delivered, deliveredText: "words",
                                               audioRelPath: "\(id).wav", createdAt: Date(timeIntervalSinceNow: -15 * 86400)))
        return url
    }

    @Test("The sweep runs at launch and again a day later, not in between")
    func oncePerDay() async throws {
        try await withCoordinator { coordinator, database in
            let launch = Date()
            #expect(coordinator.sweepIfDue(now: launch))
            let audio = try addOldAudio("old", to: database)
            #expect(!coordinator.sweepIfDue(now: launch.addingTimeInterval(23 * 3600)))
            #expect(FileManager.default.fileExists(atPath: audio.path))
            #expect(coordinator.sweepIfDue(now: launch.addingTimeInterval(24 * 3600)))
            #expect(!FileManager.default.fileExists(atPath: audio.path))
            #expect(database.historyItem(id: "old")?.deliveredText == "words")
        }
    }

    @Test("An app left open sweeps by itself, but not during a recording")
    func openApp() async throws {
        try await withCoordinator { coordinator, database in
            let clock = Clock()
            coordinator.sweepIfDue(now: clock.now)
            let audio = try addOldAudio("old", to: database)
            var idle = false, checks = 0
            let work = coordinator.sweepDaily(checkEvery: .milliseconds(5), now: { clock.now }) { checks += 1; return idle }
            defer { work.cancel() }
            clock.now += 86400
            while checks < 3 { try await Task.sleep(for: .milliseconds(5)) }
            #expect(FileManager.default.fileExists(atPath: audio.path))
            idle = true
            let limit = ContinuousClock.now + .seconds(5)
            while FileManager.default.fileExists(atPath: audio.path), ContinuousClock.now < limit {
                try await Task.sleep(for: .milliseconds(5))
            }
            #expect(!FileManager.default.fileExists(atPath: audio.path))
        }
    }
}
