import Foundation
import SQLite3
import Testing
@testable import PersonalFlowContracts

struct IndexedQuickTextTests {
    @Test func migratesLegacySnippetKeys() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var handle: OpaquePointer?
        #expect(sqlite3_open(folder.appendingPathComponent("personal-flow.db").path, &handle) == SQLITE_OK)
        let schema = """
            CREATE TABLE snippet_items (
                id TEXT PRIMARY KEY, trigger_phrase TEXT NOT NULL, expansion TEXT NOT NULL,
                starred INTEGER NOT NULL DEFAULT 0, updated_at REAL NOT NULL, deleted_at REAL,
                sensitive INTEGER NOT NULL DEFAULT 0, templates_enabled INTEGER NOT NULL DEFAULT 0,
                quick_text INTEGER NOT NULL DEFAULT 0
            );
            INSERT INTO snippet_items (id, trigger_phrase, expansion, updated_at, quick_text)
                VALUES ('one', ' Café ', 'Coffee', 1, 1), ('two', 'CAFE', 'Other', 1, 0);
            """
        #expect(sqlite3_exec(handle, schema, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(handle)
        let db = try FlowDatabase(rootDirectory: folder)
        #expect(!db.hasQuickTextTrigger("cafe"))
        var duplicate = try #require(db.listSnippets().first { $0.id == "two" })
        duplicate.deletedAt = Date()
        try db.upsertSnippet(duplicate)
        #expect(db.hasQuickTextTrigger("CAFE"))
        #expect(db.quickTextMatch(in: "cafe ")?.replacement == "Coffee ")
    }

    @Test func exactLookupTracksChangesAcrossConnections() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let reader = try FlowDatabase(rootDirectory: folder)
        let writer = try FlowDatabase(rootDirectory: folder)
        var entry = SnippetEntry(trigger: "brb", expansion: "Back soon", quickText: true)
        try writer.upsertSnippet(entry)
        #expect(reader.hasQuickTextTrigger("BRB"))
        #expect(reader.quickTextMatch(in: "🙂 BRB,")?.range == NSRange(location: 3, length: 4))
        #expect(reader.quickTextMatch(in: "🙂 BRB,")?.replacement == "Back soon,")
        for input in ["brb", "xbrb ", "name@brb ", ";brb ", "https://brb "] {
            #expect(reader.quickTextMatch(in: input) == nil)
        }
        #expect(!reader.hasQuickTextTrigger("brb "))
        let duplicate = SnippetEntry(trigger: " BRB ", expansion: "Disabled", quickText: false)
        try writer.upsertSnippet(duplicate)
        #expect(!reader.hasQuickTextTrigger("brb"))
        #expect(reader.quickTextMatch(in: "brb ") == nil)
        var deleted = duplicate
        deleted.deletedAt = Date()
        try writer.upsertSnippet(deleted)
        #expect(reader.hasQuickTextTrigger("brb"))
        entry.trigger = "later"
        try writer.upsertSnippet(entry)
        #expect(!reader.hasQuickTextTrigger("brb"))
        #expect(reader.hasQuickTextTrigger("LATER"))
        entry.deletedAt = Date()
        try writer.upsertSnippet(entry)
        #expect(!reader.hasQuickTextTrigger("later"))
    }

    @Test func normalizedCollisionAndMissingTableFailClosed() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try FlowDatabase(rootDirectory: folder)
        #expect(db.quickTextMatch(in: "cafe ") == nil)
        try db.upsertSnippet(SnippetEntry(trigger: "cafe", expansion: "Coffee", quickText: true))
        try db.upsertSnippet(SnippetEntry(trigger: "café", expansion: "Other", quickText: false))
        #expect(!db.hasQuickTextTrigger("cafe"))
        #expect(db.quickTextMatch(in: "cafe ") == nil)
        var handle: OpaquePointer?
        #expect(sqlite3_open(db.databaseURL.path, &handle) == SQLITE_OK)
        defer { sqlite3_close(handle) }
        #expect(sqlite3_exec(handle, "DROP TABLE snippet_items", nil, nil, nil) == SQLITE_OK)
        #expect(!db.hasQuickTextTrigger("cafe"))
        #expect(db.quickTextMatch(in: "cafe ") == nil)
    }
}
