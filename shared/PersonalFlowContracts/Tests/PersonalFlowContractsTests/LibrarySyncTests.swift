import Foundation
import Testing
@testable import PersonalFlowContracts

struct LibrarySyncTests {
    @Test func privateSpellingsAndAliases() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try FlowDatabase(rootDirectory: root)
        try db.saveLibraryWord("  Mistfern ")
        try db.saveLibraryWord("Mistfern")
        #expect(db.listVocabulary().count == 1)
        #expect(db.listVocabulary().first?.wrong == "")
        #expect(TextPipeline.applyVocabulary("a mist fern", entries: db.listVocabulary()) == "a mist fern")
        try db.saveLibraryWord("Mistfern", replacing: " mist fern ")
        try db.saveLibraryWord("Mistfern", replacing: "missed fern")
        try db.saveLibraryWord("Sunseed")
        #expect(db.listVocabulary().count == 4)
        #expect(TextPipeline.applyVocabulary("mist fern", entries: db.listVocabulary()) == "Mistfern")
        #expect(db.personalWords(limit: 2) == ["Mistfern", "Sunseed"])
        #expect(db.personalWords(limit: 0).isEmpty)
        try db.removeLibraryEntry(try #require(db.listVocabulary().first { $0.wrong == "mist fern" }))
        #expect(db.listVocabulary().count == 3)
        #expect(db.personalWords(limit: 2) == ["Mistfern", "Sunseed"])
    }

    @Test func legacyCopiesStayDeletedAndAliasesKeepMetadata() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try FlowDatabase(rootDirectory: root)
        let alias = VocabEntry(wrong: "cloud fin", correct: "Cloudfin", phoneticHint: "fin", starred: true)
        try db.upsertVocabulary(alias)
        try db.saveLibraryWord("CloudFin", replacing: "cloud fin")
        let revised = try #require(db.listVocabulary().first)
        #expect(revised.id == alias.id)
        #expect(revised.starred && revised.phoneticHint == "fin")
        #expect(revised.correct == "CloudFin")
        try db.removeLibraryEntry(revised)
        let stale = VocabEntry(wrong: alias.wrong, correct: alias.correct, updatedAt: alias.updatedAt)
        try db.upsertVocabulary(stale, onlyIfNewer: true)
        #expect(db.listVocabulary().isEmpty)
        #expect(db.listVocabulary(includeDeleted: true).contains { $0.id == alias.id && $0.deletedAt != nil })
    }

    @Test func migrationPreservesEditsAndRejectsStaleDeletes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try FlowDatabase(rootDirectory: root)
        let peer = try FlowDatabase(rootDirectory: root)
        #expect(try db.migrateLibraryWord("Snowmint"))
        let old = try #require(db.listVocabulary().first)
        try peer.saveLibraryWord("SnowMint")
        #expect(try db.migrateLibraryWord("snowmint") == false)
        #expect(throws: FlowDatabaseError.self) { try db.removeLibraryEntry(old) }
        #expect(db.personalWords(limit: 10) == ["SnowMint"])
        try db.removeLibraryEntry(try #require(db.listVocabulary().first))
        #expect(try db.migrateLibraryWord("snowmint") == false)
        #expect(db.listVocabulary().isEmpty)
        try db.saveLibraryWord("Pearlwood", replacing: "pearl wood")
        let before = db.listVocabulary(includeDeleted: true)
        #expect(try db.migrateLibraryWord("pearlwood") == false)
        #expect(db.listVocabulary(includeDeleted: true) == before)
    }

    @Test func encryptedLibraryIsolationAndDeletion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try FlowDatabase(rootDirectory: root.appendingPathComponent("first"))
        let second = try FlowDatabase(rootDirectory: root.appendingPathComponent("second"))
        let other = try FlowDatabase(rootDirectory: root.appendingPathComponent("other"))
        let key = EncryptedGistSync.generateAESKeyBase64()
        func snapshot(_ db: FlowDatabase) throws -> SyncSnapshot {
            let data = try EncryptedGistSync.encrypt(
                SyncSnapshot(vocabulary: db.listVocabulary(includeDeleted: true)), keyBase64: key)
            #expect(throws: (any Error).self) {
                try EncryptedGistSync.decrypt(data, keyBase64: EncryptedGistSync.generateAESKeyBase64())
            }
            return try EncryptedGistSync.decrypt(data, keyBase64: key)
        }
        try first.saveLibraryWord("Frostbloom")
        try second.saveLibraryWord("frostbloom")
        try other.saveLibraryWord("Amberleaf")
        let stale = try snapshot(first)
        let merged = try EncryptedGistSync.merge(local: snapshot(second), remote: stale)
        #expect(merged.vocabulary.count == 1)
        for item in merged.vocabulary { try second.upsertVocabulary(item, onlyIfNewer: true) }
        try second.removeLibraryEntry(try #require(second.listVocabulary().first))
        let deleted = try snapshot(second)
        #expect(deleted.vocabulary.first?.deletedAt != nil)
        for item in deleted.vocabulary + stale.vocabulary { try first.upsertVocabulary(item, onlyIfNewer: true) }
        #expect(first.personalWords(limit: 10).isEmpty)
        #expect(other.personalWords(limit: 10) == ["Amberleaf"])
        try first.saveLibraryWord("Frostbloom")
        #expect(first.personalWords(limit: 10) == ["Frostbloom"])
    }
}
