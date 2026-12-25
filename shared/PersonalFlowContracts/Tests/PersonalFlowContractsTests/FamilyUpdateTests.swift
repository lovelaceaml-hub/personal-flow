import Foundation
import SQLite3
import Testing
@testable import PersonalFlowContracts

/// What a family phone keeps when version 3.1 becomes the app that every phone has.
@Suite("Update of a family phone from 3.1")
struct FamilyUpdateTests {
    private func updated(_ body: (FlowDatabase, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pf-family-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("recordings"), withIntermediateDirectories: true)
        var db: OpaquePointer?
        #expect(sqlite3_open(root.appendingPathComponent("personal-flow.db").path, &db) == SQLITE_OK)
        #expect(sqlite3_exec(db, FamilyLibrary31.sql, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)
        try Data([1, 2, 3]).write(to: root.appendingPathComponent("recordings/family-dictation-4.wav"))
        try body(FlowDatabase(rootDirectory: root), root)
        // The next start finds the same.
        try body(FlowDatabase(rootDirectory: root), root)
    }

    @Test("History, words, quick texts, notes, styles and settings stay")
    func library() throws {
        try updated { db, root in
            for n in 0..<6 {
                let item = try #require(db.historyItem(id: "family-dictation-\(n)"))
                #expect(item.rawText == "sample number \(n)" && item.deliveredText == "Sample number \(n)." && item.deletedAt == nil)
                #expect(item.pinned == (n == 1) && item.createdAt == Date(timeIntervalSince1970: 1_797_800_000 - Double(n) * 86400))
            }
            #expect(db.historyItem(id: "family-dictation-4")?.canRetry == true)
            #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("recordings/family-dictation-4.wav").path))

            let words = db.listVocabulary()
            #expect(words.contains { $0.wrong == "mira bell" && $0.correct == "Mirabel" && $0.starred })
            #expect(words.contains { $0.correct == "Zephyrine" })
            #expect(db.listSnippets().contains { $0.trigger == "Café hours" && $0.expansion == "Open 9 to 5." && $0.quickText == true })
            #expect(db.listNotes().contains { $0.title == "Shopping" && $0.body == "Apples and rice" && $0.pinned })

            let styles = db.listTones()
            #expect(styles.first { $0.id == "family-tone-1" }?.instructions == "Write cheerfully.")
            #expect(styles.first { $0.id == "casual" }?.instructions == "Relaxed, with short sentences.")
            #expect(styles.contains { $0.name == "Thank you note" && $0.instructions.contains("Turn this into a thank you note.") })
            #expect(db.defaultStyleID(for: .keyboard) == "family-tone-1")
            let writing = db.resolveWritingProfile(forBundleID: nil)
            #expect(writing.structurePrompts && !writing.smartFormatting)
        }
    }

    @Test("Meetings stay")
    func meetings() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pf-family-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("MeetingArchive/\(MeetingArchive.defaultProfileID.uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(FamilyLibrary31.meeting.utf8).write(to: folder.appendingPathComponent("00000000-0000-4000-8000-000000000001.json"))
        let meeting = try #require(try await MeetingArchive(directory: root, profileID: MeetingArchive.defaultProfileID).records().first)
        #expect(meeting.title == "Garden plan" && meeting.segments.map(\.text) == ["We decided to plant tulips."])
    }

    @Test("The connection works on without a new code, also after a setting is saved")
    func connection() throws {
        final class Store: KeychainBackend, @unchecked Sendable {
            var data = Data(FamilyLibrary31.config.utf8)
            func readData(service: String, account: String, accessGroup: String?) throws -> Data? { data }
            func writeData(_ data: Data, service: String, account: String, accessGroup: String?) throws { self.data = data }
        }
        let store = Store()
        let vault = KeychainVault(backend: store, service: "test", account: "test", accessGroup: nil)
        let config = try vault.loadConfigOrThrow()
        #expect(config.profile == .family && config.family?.authorization == String(repeating: "c", count: 64))
        #expect(config.offlineReady && !config.realtimeStreamingEnabled && !config.hasSyncConfig)
        try vault.updateConfig { $0.nearVoiceOnly = true }
        let saved = try JSONDecoder().decode(CloudConfig.self, from: store.data)
        #expect(saved.family == config.family && saved.nearVoiceOnly)
        // Every service is asked through the relay, never with the word that 3.1 saved in place of a key.
        #expect([saved.openAIKey, saved.anthropicKey, saved.groqKey, saved.deepgramKey].allSatisfy { $0 == saved.family?.credential })
    }
}
