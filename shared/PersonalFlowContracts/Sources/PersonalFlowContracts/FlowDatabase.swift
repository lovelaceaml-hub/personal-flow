import CryptoKit
import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum FlowDatabaseError: Error, LocalizedError, Sendable {
    case openFailed(String)
    case prepareFailed(String)
    case stepFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let m), .prepareFailed(let m), .stepFailed(let m):
            return m
        }
    }
}

/// Thread-safe SQLite3 ledger for History, Vocabulary, Snippets, Cleanup Styles, Quick Notes, and Settings.
/// Enforces owner-only 0700/0600 permissions on macOS and DataProtection on iOS.
public final class FlowDatabase: @unchecked Sendable {
    public let rootDirectory: URL
    public let databaseURL: URL
    public let recordingsDirectory: URL
    private let lock = NSRecursiveLock()
    private var db: OpaquePointer?
    private var snippetWrites = 0

    static func defaultMacRootDirectory() -> URL {
        #if os(macOS)
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".personal-flow", isDirectory: true)
        #else
        return defaultIOSRootDirectory()
        #endif
    }

    static func defaultIOSRootDirectory() -> URL {
        if let container = AppGroup.containerURL() {
            return container.appendingPathComponent("flow-data", isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PersonalFlow", isDirectory: true)
    }

    public static func defaultDatabase() throws -> FlowDatabase {
        #if os(iOS)
        return try FlowDatabase(rootDirectory: defaultIOSRootDirectory())
        #else
        return try FlowDatabase(rootDirectory: defaultMacRootDirectory())
        #endif
    }

    public init(rootDirectory: URL) throws {
        self.rootDirectory = rootDirectory
        self.databaseURL = rootDirectory.appendingPathComponent("personal-flow.db", isDirectory: false)
        self.recordingsDirectory = rootDirectory.appendingPathComponent("recordings", isDirectory: true)

        try ensurePrivateDirectory(rootDirectory)
        try ensurePrivateDirectory(recordingsDirectory)

        var handle: OpaquePointer?
        if sqlite3_open_v2(databaseURL.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            sqlite3_close(handle)
            throw FlowDatabaseError.openFailed("Could not open SQLite database: \(msg)")
        }
        sqlite3_busy_timeout(handle, 2_000)
        self.db = handle
        try hardenDatabaseFiles()
        try migrateSchema()
        try seedDefaultsIfNeeded()
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    // MARK: - Private Filesystem Hardening

    func ensurePrivateDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        #if os(macOS)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        #elseif os(iOS)
        try? (url as NSURL).setResourceValue(URLFileProtection.completeUntilFirstUserAuthentication, forKey: .fileProtectionKey)
        #endif
    }

    func hardenFile(_ url: URL) {
        #if os(macOS)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #elseif os(iOS)
        try? (url as NSURL).setResourceValue(URLFileProtection.completeUntilFirstUserAuthentication, forKey: .fileProtectionKey)
        #endif
    }

    private func hardenDatabaseFiles() throws {
        hardenFile(databaseURL)
        for suffix in ["-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: databaseURL.path + suffix)
            if FileManager.default.fileExists(atPath: sidecar.path) {
                hardenFile(sidecar)
            }
        }
    }

    // MARK: - Schema & Legacy Migration

    /// Every write inside `body` lands together or not at all, with one disk commit.
    func transaction<Value>(_ body: () throws -> Value) throws -> Value {
        try lock.withLock {
            try exec("BEGIN IMMEDIATE TRANSACTION;")
            do {
                let result = try body()
                try exec("COMMIT;")
                return result
            } catch {
                try? exec("ROLLBACK;")
                throw error
            }
        }
    }

    private func migrateSchema() throws {
        try lock.withLock {
            try exec("""
            PRAGMA journal_mode=WAL;
            PRAGMA synchronous=NORMAL;
            PRAGMA wal_autocheckpoint=100;
            PRAGMA foreign_keys=ON;

            CREATE TABLE IF NOT EXISTS history_items (
                id TEXT PRIMARY KEY,
                source TEXT NOT NULL,
                state TEXT NOT NULL,
                raw_text TEXT NOT NULL DEFAULT '',
                polished_text TEXT NOT NULL DEFAULT '',
                delivered_text TEXT NOT NULL DEFAULT '',
                selection_original TEXT,
                audio_rel_path TEXT,
                app_bundle_id TEXT,
                app_name TEXT,
                tone_id TEXT,
                asr_model TEXT,
                polish_model TEXT,
                polish_skipped_reason TEXT,
                semantic_guard_triggered INTEGER NOT NULL DEFAULT 0,
                error_code TEXT,
                error_message TEXT,
                duration_ms INTEGER NOT NULL DEFAULT 0,
                asr_ms INTEGER NOT NULL DEFAULT 0,
                polish_ms INTEGER NOT NULL DEFAULT 0,
                word_count INTEGER NOT NULL DEFAULT 0,
                pinned INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL,
                deleted_at REAL
            );
            CREATE INDEX IF NOT EXISTS idx_history_created ON history_items(created_at DESC);
            CREATE INDEX IF NOT EXISTS idx_history_retryable ON history_items(created_at DESC)
                WHERE deleted_at IS NULL AND state = 'failed_retryable' AND audio_rel_path IS NOT NULL;

            CREATE TABLE IF NOT EXISTS vocabulary_items (
                id TEXT PRIMARY KEY,
                wrong TEXT NOT NULL,
                correct TEXT NOT NULL,
                phonetic_hint TEXT NOT NULL DEFAULT '',
                starred INTEGER NOT NULL DEFAULT 0,
                updated_at REAL NOT NULL,
                deleted_at REAL
            );

            CREATE TABLE IF NOT EXISTS snippet_items (
                id TEXT PRIMARY KEY,
                trigger_phrase TEXT NOT NULL,
                expansion TEXT NOT NULL,
                starred INTEGER NOT NULL DEFAULT 0,
                updated_at REAL NOT NULL,
                deleted_at REAL
            );

            CREATE TABLE IF NOT EXISTS tone_profiles (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                instructions TEXT NOT NULL,
                is_built_in INTEGER NOT NULL DEFAULT 0,
                updated_at REAL NOT NULL,
                deleted_at REAL
            );

            CREATE TABLE IF NOT EXISTS app_tone_mappings (
                bundle_id TEXT PRIMARY KEY,
                app_name TEXT NOT NULL,
                tone_id TEXT NOT NULL,
                updated_at REAL NOT NULL,
                deleted_at REAL
            );

            CREATE TABLE IF NOT EXISTS transform_specs (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                instruction TEXT NOT NULL,
                is_expanding INTEGER NOT NULL DEFAULT 0,
                is_built_in INTEGER NOT NULL DEFAULT 0,
                updated_at REAL NOT NULL,
                deleted_at REAL
            );

            CREATE TABLE IF NOT EXISTS quick_notes (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                body TEXT NOT NULL,
                pinned INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL,
                deleted_at REAL
            );
            CREATE INDEX IF NOT EXISTS idx_notes_updated ON quick_notes(updated_at DESC);

            -- Recordings waiting out the time for Undo. Only on this device, never synced.
            CREATE TABLE IF NOT EXISTS pending_deletes (
                id TEXT PRIMARY KEY,
                note_title TEXT,
                note_body TEXT
            );

            CREATE TABLE IF NOT EXISTS kv_settings (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );
            """)

            try migrateLegacyTablesIfPresentLocked()
            let snippetColumns = Set(try queryRowsLocked("PRAGMA table_info(snippet_items)").compactMap { $0[1] as? String })
            if !snippetColumns.contains("sensitive") {
                try exec("ALTER TABLE snippet_items ADD COLUMN sensitive INTEGER NOT NULL DEFAULT 0")
            }
            if !snippetColumns.contains("quick_text") {
                try exec("ALTER TABLE snippet_items ADD COLUMN quick_text INTEGER NOT NULL DEFAULT 0")
            }
            if !snippetColumns.contains("templates_enabled") {
                try exec("ALTER TABLE snippet_items ADD COLUMN templates_enabled INTEGER NOT NULL DEFAULT 0")
            }
            // Persist the same Unicode folding used by the library. SQLite NOCASE
            // alone cannot detect accented or whitespace-normalized collisions.
            if !snippetColumns.contains("trigger_key") {
                try exec("BEGIN IMMEDIATE TRANSACTION;")
                do {
                    let columns = Set(try queryRowsLocked("PRAGMA table_info(snippet_items)").compactMap { $0[1] as? String })
                    if !columns.contains("trigger_key") {
                        try exec("ALTER TABLE snippet_items ADD COLUMN trigger_key TEXT")
                        let rows = try queryRowsLocked("SELECT id, trigger_phrase FROM snippet_items")
                        for row in rows {
                            guard let id = row[0] as? String, let trigger = row[1] as? String else { continue }
                            try runLocked("UPDATE snippet_items SET trigger_key = ? WHERE id = ?",
                                          params: [SnippetCSV.normalizedTrigger(trigger), id])
                        }
                    }
                    try exec("COMMIT;")
                } catch {
                    try? exec("ROLLBACK;")
                    throw error
                }
            }
            // The app and its keyboard may both open right after an update, so only one of them adds these.
            func missing() throws -> [(String, String)] {
                let columns = Set(try queryRowsLocked("PRAGMA table_info(tone_profiles)").compactMap { $0[1] as? String })
                return [("summary", "TEXT"), ("freedom", "TEXT"), ("example_before", "TEXT"), ("example_after", "TEXT"),
                        ("position", "REAL"), ("is_hidden", "INTEGER"), ("for_selections", "INTEGER"), ("arranged_at", "REAL")].filter { !columns.contains($0.0) }
            }
            if try !missing().isEmpty {
                try transaction {
                    for (column, type) in try missing() { try exec("ALTER TABLE tone_profiles ADD COLUMN \(column) \(type)") }
                }
            }
            try exec("CREATE INDEX IF NOT EXISTS idx_snippet_trigger_key ON snippet_items(trigger_key) WHERE deleted_at IS NULL")
        }
        try hardenDatabaseFiles()
    }

    private func migrateLegacyTablesIfPresentLocked() throws {
        // Check if legacy v1 `vocabulary`, `snippets`, or `dictations` tables exist and haven't been migrated yet.
        if (try queryIntLocked("SELECT COUNT(*) FROM kv_settings WHERE key = 'v2_legacy_migrated'")) > 0 {
            return
        }

        let hasLegacyVocab = (try queryIntLocked("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name='vocabulary'")) > 0
        if hasLegacyVocab {
            let rows = try queryRowsLocked("SELECT wrong, correct, created_at FROM vocabulary WHERE enabled = 1")
            for row in rows {
                let wrong = row[0] as? String ?? ""
                let correct = row[1] as? String ?? ""
                guard !wrong.isEmpty, !correct.isEmpty else { continue }
                let id = "legacy-vocab-\(wrong.lowercased().hashValue)"
                try runLocked(
                    "INSERT OR IGNORE INTO vocabulary_items (id, wrong, correct, phonetic_hint, starred, updated_at) VALUES (?, ?, ?, '', 0, ?)",
                    params: [id, wrong, correct, Date().timeIntervalSince1970]
                )
            }
        }

        let hasLegacySnippets = (try queryIntLocked("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name='snippets'")) > 0
        if hasLegacySnippets {
            let rows = try queryRowsLocked("SELECT trigger_phrase, expansion FROM snippets WHERE enabled = 1")
            for row in rows {
                let trigger = row[0] as? String ?? ""
                let expansion = row[1] as? String ?? ""
                guard !trigger.isEmpty, !expansion.isEmpty else { continue }
                let id = "legacy-snip-\(trigger.lowercased().hashValue)"
                try runLocked(
                    "INSERT OR IGNORE INTO snippet_items (id, trigger_phrase, expansion, starred, updated_at) VALUES (?, ?, ?, 0, ?)",
                    params: [id, trigger, expansion, Date().timeIntervalSince1970]
                )
            }
        }

        let hasLegacyDictations = (try queryIntLocked("SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name='dictations'")) > 0
        if hasLegacyDictations {
            let rows = try queryRowsLocked(
                "SELECT request_id, source, audio_path, audio_seconds, state, delivered_text, asr_model, polish_model, created_at, updated_at, kind FROM dictations ORDER BY created_at DESC LIMIT 200"
            )
            for row in rows {
                let reqID = row[0] as? String ?? UUID().uuidString.lowercased()
                let rawSource = row[1] as? String ?? "mac"
                let kind = row[10] as? String ?? "dictation"
                let source: String = {
                    if kind == "command" { return AudioSourceKind.macCommand.rawValue }
                    if rawSource == "iphone_keyboard" { return AudioSourceKind.iPhoneKeyboard.rawValue }
                    if rawSource == "iphone_app" { return AudioSourceKind.iPhoneApp.rawValue }
                    return AudioSourceKind.macDictation.rawValue
                }()
                let delivered = row[5] as? String ?? ""
                let state = (row[4] as? String) == "delivered" ? FlowRequestState.delivered.rawValue : FlowRequestState.saved.rawValue
                let seconds = row[3] as? Double ?? 0
                let created = row[8] as? Double ?? Date().timeIntervalSince1970
                let updated = row[9] as? Double ?? created
                let words = delivered.split(whereSeparator: { $0.isWhitespace }).count
                try runLocked(
                    """
                    INSERT OR IGNORE INTO history_items
                    (id, source, state, raw_text, polished_text, delivered_text, asr_model, polish_model, duration_ms, word_count, created_at, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    params: [
                        reqID, source, state, delivered, delivered, delivered,
                        row[6] as? String, row[7] as? String,
                        Int(seconds * 1000), words, created, updated
                    ]
                )
            }
        }

        try runLocked("INSERT OR REPLACE INTO kv_settings (key, value) VALUES ('v2_legacy_migrated', '1')")
    }

    private func seedDefaultsIfNeeded() throws {
        try transaction {
            // New wording reaches a built-in style that nobody edited. An edited one is always newer.
            for tone in ToneProfile.builtInDefaults { try upsertTone(tone, onlyIfNewer: true) }
            for t in TransformSpec.builtInDefaults {
                try runLocked(
                    "INSERT OR IGNORE INTO transform_specs (id, name, instruction, is_expanding, is_built_in, updated_at) VALUES (?, ?, ?, ?, 1, ?)",
                    params: [t.id, t.name, t.instruction, t.isExpanding ? 1 : 0, t.updatedAt.timeIntervalSince1970]
                )
            }
            for mapping in AppToneMapping.builtInDefaults {
                try runLocked(
                    "INSERT OR IGNORE INTO app_tone_mappings (bundle_id, app_name, tone_id, updated_at) VALUES (?, ?, ?, ?)",
                    params: [mapping.bundleID, mapping.appName, mapping.toneID, mapping.updatedAt.timeIntervalSince1970]
                )
            }
            guard getSetting(Self.stylesStarted) == nil else {
                try adoptOldWritingSettings()
                return try rememberOldChoices()
            }
            // Before anything below is written, so only choices from before styles are older.
            try saveSetting(String(Date().timeIntervalSince1970), as: Self.stylesStarted)
            try releaseWaitingRecordings()
            try keepEditedTonesForTheirApps()
            try adoptOldWritingSettings()
            try saveSetting("", as: Self.rewritesKnown)
            try rememberOldChoices()
        }
    }

    private static let stylesStarted = "styles_started"
    /// When this device got styles.
    var stylesStartedAt: Date { Date(timeIntervalSince1970: getSetting(Self.stylesStarted).flatMap(Double.init) ?? 0) }
    private static let rewritesNews = "style_rewrites_news"
    /// The released styles at the last launch.
    private static let rewritesKnown = "style_rewrites_known"

    /// A tone somebody edited before styles was used in the apps that shipped with it, so it is their choice there.
    private func keepEditedTonesForTheirApps() throws {
        guard !Self.isPhone else { return }
        let tones = listTones()
        for var app in listAppToneMappings() where app.isShipped {
            guard let tone = tones.first(where: { $0.id == app.toneID }),
                  tone.instructions != ToneProfile.original(id: tone.id)?.instructions else { continue }
            app.updatedAt = Date()
            try upsertAppToneMapping(app)
        }
    }

    /// Every recording used to keep the tone it was going to get, chosen or not. One that still waits for Retry
    /// forgets a tone that came from its app or a default, so it is written like a new one. A tone picked for it stays,
    /// with the cleanup strength its app had.
    private func releaseWaitingRecordings() throws {
        let rows = try queryRowsLocked("""
            SELECT id, tone_id, lower(COALESCE(app_bundle_id, '')), source FROM history_items
            WHERE tone_id IS NOT NULL AND audio_rel_path IS NOT NULL AND deleted_at IS NULL AND state NOT IN (\(Self.finishedStates))
            """)
        let apps = Dictionary(listAppToneMappings().map { ($0.bundleID.lowercased(), $0.toneID) }, uniquingKeysWith: { first, _ in first })
        for row in rows {
            guard let id = row[0] as? String, let tone = row[1] as? String, let app = row[2] as? String else { continue }
            let source = (row[3] as? String).flatMap(AudioSourceKind.init(rawValue:))
            let given = [ToneProfile.automaticID, apps[app], Self.kind(ofApp: app), source.map { defaultStyleID(for: $0.stylePlace) }]
            let strength = resolveWritingProfile(forBundleID: app).strength
            let kept = given.contains(tone) ? nil : strength == .legacy ? tone : try combinedStyle(tone, strength)
            // Newer than the other device's copy, or both would send theirs in every sync.
            if kept != tone { try runLocked("UPDATE history_items SET tone_id = ?, updated_at = updated_at + 0.001 WHERE id = ?", params: [kept, id]) }
        }
    }

    private func savedIDs(_ key: String) -> [String] { (getSetting(key) ?? "").split(separator: ",").map(String.init) }

    /// Chosen styles that only cleaned up until this version and rewrite from now on. Each says so once.
    private func rememberOldChoices() throws {
        let new = ToneProfile.released.subtracting(savedIDs(Self.rewritesKnown))
        guard !new.isEmpty else { return }
        let rewriting = listTones().filter { style in
            [.reword, .reshape].contains(style.allowedFreedom) && new.contains(ToneProfile.rewriting.contains(style.id) ? style.id : ToneProfile.ownID)
        }
        let chosen = StylePlace.allCases.map(defaultStyleID(for:)) + listAppToneMappings().filter { !$0.isShipped }.map(\.toneID)
        let news = Set(chosen).intersection(rewriting.map(\.id)).union(savedIDs(Self.rewritesNews))
        try saveSetting(news.sorted().joined(separator: ","), as: Self.rewritesNews)
        try saveSetting(new.union(savedIDs(Self.rewritesKnown)).sorted().joined(separator: ","), as: Self.rewritesKnown)
    }

    /// What the first rewrite under an old choice should mention, once for each style.
    func takeRewriteNews(for style: ToneProfile) -> String? {
        func waiting() -> [String] { savedIDs(Self.rewritesNews) }
        guard waiting().contains(style.id) else { return nil }
        let isFirst = try? transaction {
            let before = waiting()
            try saveSetting(before.filter { $0 != style.id }.joined(separator: ","), as: Self.rewritesNews)
            return before.contains(style.id)
        }
        guard isFirst == true else { return nil }
        // Set to keep the wording since then, it does not.
        guard style.rewrites else { return nil }
        return "\(style.name) now rewrites. For light cleanup, choose Automatic."
    }

    // MARK: - Settings (Atomic Multi-Key)

    public func getSetting(_ key: String) -> String? {
        lock.withLock {
            let rows = (try? queryRowsLocked("SELECT value FROM kv_settings WHERE key = ?", params: [key])) ?? []
            return rows.first?.first as? String
        }
    }

    public func getSettingBool(_ key: String, default defaultValue: Bool) -> Bool {
        guard let raw = getSetting(key) else { return defaultValue }
        return raw == "1" || raw.lowercased() == "true"
    }

    public func setSettings(_ pairs: [String: String]) throws {
        try transaction {
            for (k, v) in pairs {
                try runLocked("INSERT OR REPLACE INTO kv_settings (key, value) VALUES (?, ?)", params: [k, v])
            }
        }
    }

    // MARK: - History

    public func upsertHistory(_ item: HistoryItem) throws {
        try upsertHistory(item, onlyIfNewer: false)
    }

    func upsertHistory(_ item: HistoryItem, onlyIfNewer: Bool) throws {
        try lock.withLock { try upsertHistoryLocked(item, preservingDeletion: false, onlyIfNewer: onlyIfNewer) }
    }

    /// Who may transcribe a recording. The app and the keyboard share this file, so only it can decide.
    enum RecordingClaim: Equatable {
        /// The caller owns the recording now. The row keeps its place in History and its pin.
        case started(HistoryItem)
        case inProgress
        /// Finished, or already tried by whoever the caller was waiting for.
        case settled(HistoryItem)
    }

    /// Takes a recording for transcription in one step, so it is never uploaded twice at once.
    func claimRecording(_ item: HistoryItem, afterWaiting: Bool = false) throws -> RecordingClaim {
        try transaction {
            if try isPendingDeleteLocked(item.id) { throw CancellationError() }
            var item = item
            if let earlier = historyItem(id: item.id) {
                if FlowRequestState.finished.contains(earlier.state), earlier.deletedAt == nil { return .settled(earlier) }
                if FlowRequestState.inProgress.contains(earlier.state), earlier.deletedAt == nil { return .inProgress }
                // An attempt that was cut off gave no answer, so this one takes over.
                if afterWaiting, earlier.errorCode != "interrupted" { return .settled(earlier) }
                item.pinned = earlier.pinned
                item.createdAt = earlier.createdAt
            }
            try upsertHistoryLocked(item, preservingDeletion: true)
            return .started(item)
        }
    }

    /// Pipeline writes cannot resurrect a row deleted while transcription was running, or replace
    /// words that arrived by another route with a failure.
    /// A Quick Note and its history record commit together. While the recording waits for its delete, the
    /// note is held with the mark: Undo adds it, and the delete drops it.
    func savePipelineHistory(_ item: HistoryItem, note: QuickNote? = nil) throws {
        try transaction {
            try upsertHistoryLocked(item, preservingDeletion: true)
            guard let note else { return }
            if try isPendingDeleteLocked(item.id) {
                try runLocked("UPDATE pending_deletes SET note_title = ?, note_body = ? WHERE id = ?",
                              params: [note.title, note.body, item.id])
            } else {
                try upsertNoteLocked(note)
            }
        }
    }

    /// Saves a dictation that was written again, with its note unless that was edited by hand. Returns whether
    /// the note changed too. A dictation that was deleted meanwhile, or waits for that, stays as it is.
    /// `replacing` is the dictation from before a new transcription, when there was one. It must still be the same, and a
    /// note that got other words from the wand keeps them.
    func saveRestyled(_ item: HistoryItem, replacing old: HistoryItem? = nil, title: (String) -> String) throws -> Bool {
        try transaction {
            guard let stored = historyItem(id: item.id), stored.deletedAt == nil, stored.rawText == (old ?? item).rawText,
                  old.map({ $0.deliveredText == stored.deliveredText && $0.toneID == stored.toneID }) ?? true,
                  try !isPendingDeleteLocked(item.id) else { throw CancellationError() }
            var item = item
            item.pinned = stored.pinned // It may have been pinned while the service was writing.
            try upsertHistoryLocked(item, preservingDeletion: true)
            guard var note = listNotes().first(where: { $0.id == item.id }), note.body == stored.deliveredText,
                  old == nil || stored.isAsWritten else { return false }
            if note.title == title(stored.deliveredText) { note.title = title(item.deliveredText) } // Not one typed by hand.
            note.body = item.deliveredText
            note.updatedAt = item.updatedAt
            try upsertNoteLocked(note)
            return true
        }
    }

    // MARK: - Pending deletes

    /// Leaves out recordings that wait for their delete.
    private static let notPendingDelete = "id NOT IN (SELECT id FROM pending_deletes)"

    private func isPendingDeleteLocked(_ id: String) throws -> Bool {
        try queryIntLocked("SELECT EXISTS(SELECT 1 FROM pending_deletes WHERE id = ?)", params: [id]) > 0
    }

    /// From now on nothing sends this recording or turns it into a note, until the delete is carried out or
    /// taken back. An attempt that is already running may finish, so Undo still has its words.
    func markPendingDelete(id: String) throws {
        try lock.withLock { try runLocked("INSERT OR IGNORE INTO pending_deletes (id) VALUES (?)", params: [id]) }
    }

    /// Undo. A note whose transcription finished in the meantime appears now.
    func clearPendingDelete(id: String) throws {
        try transaction {
            let rows = try queryRowsLocked("SELECT note_title, note_body FROM pending_deletes WHERE id = ?", params: [id])
            try runLocked("DELETE FROM pending_deletes WHERE id = ?", params: [id])
            guard let row = rows.first, let title = row[0] as? String, let body = row[1] as? String,
                  try queryIntLocked("SELECT COUNT(*) FROM history_items WHERE deleted_at IS NULL AND id = ?", params: [id]) > 0
            else { return }
            try upsertNoteLocked(QuickNote(id: id, title: title, body: body))
        }
    }

    /// Marks left by an app that ended before its delete was carried out. Those recordings come back whole.
    func restorePendingDeletes() throws {
        let ids = try lock.withLock { try queryRowsLocked("SELECT id FROM pending_deletes").compactMap { $0.first as? String } }
        for id in ids { try clearPendingDelete(id: id) }
    }

    func pendingDeleteIDs() -> Set<String> {
        lock.withLock { Set(((try? queryRowsLocked("SELECT id FROM pending_deletes")) ?? []).compactMap { $0.first as? String }) }
    }

    /// `onlyIfNewer` is for rows from another device, and decides like `HistoryItem.replaces`.
    private func upsertHistoryLocked(_ item: HistoryItem, preservingDeletion: Bool, onlyIfNewer: Bool = false) throws {
        try runLocked(
            """
            INSERT INTO history_items (
                id, source, state, raw_text, polished_text, delivered_text, selection_original,
                audio_rel_path, app_bundle_id, app_name, tone_id, asr_model, polish_model,
                polish_skipped_reason, semantic_guard_triggered, error_code, error_message,
                duration_ms, asr_ms, polish_ms, word_count, pinned, created_at, updated_at, deleted_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                source = excluded.source,
                state = excluded.state,
                raw_text = excluded.raw_text,
                polished_text = excluded.polished_text,
                delivered_text = excluded.delivered_text,
                selection_original = excluded.selection_original,
                audio_rel_path = COALESCE(excluded.audio_rel_path, history_items.audio_rel_path),
                app_bundle_id = excluded.app_bundle_id,
                app_name = excluded.app_name,
                tone_id = excluded.tone_id,
                asr_model = excluded.asr_model,
                polish_model = excluded.polish_model,
                polish_skipped_reason = excluded.polish_skipped_reason,
                semantic_guard_triggered = excluded.semantic_guard_triggered,
                error_code = excluded.error_code,
                error_message = excluded.error_message,
                duration_ms = excluded.duration_ms,
                asr_ms = excluded.asr_ms,
                polish_ms = excluded.polish_ms,
                word_count = excluded.word_count,
                pinned = excluded.pinned,
                created_at = CASE WHEN ? THEN excluded.created_at ELSE history_items.created_at END,
                updated_at = excluded.updated_at,
                deleted_at = excluded.deleted_at
            WHERE (? = 0 OR (history_items.deleted_at IS NULL
                   AND (history_items.state NOT IN (\(Self.finishedStates)) OR excluded.state IN (\(Self.finishedStates)))))
              AND (? = 0 OR CASE
                    WHEN (excluded.deleted_at IS NOT NULL OR excluded.state IN (\(Self.finishedStates)))
                      <> (history_items.deleted_at IS NOT NULL OR history_items.state IN (\(Self.finishedStates)))
                    THEN excluded.deleted_at IS NOT NULL OR excluded.state IN (\(Self.finishedStates))
                    ELSE excluded.updated_at > history_items.updated_at END)
            """,
            params: [
                item.id, item.source.rawValue, item.state.rawValue,
                item.rawText, item.polishedText, item.deliveredText, item.selectionOriginal,
                item.audioRelPath, item.appBundleID, item.appName, item.toneID,
                item.asrModel, item.polishModel, item.polishSkippedReason,
                item.semanticGuardTriggered ? 1 : 0, item.errorCode, item.errorMessage,
                item.durationMS, item.asrMS, item.polishMS, item.wordCount,
                item.pinned ? 1 : 0, item.createdAt.timeIntervalSince1970,
                item.updatedAt.timeIntervalSince1970, item.deletedAt?.timeIntervalSince1970,
                onlyIfNewer ? 1 : 0, preservingDeletion ? 1 : 0, onlyIfNewer ? 1 : 0
            ]
        )
        if preservingDeletion, sqlite3_changes(db) == 0 { throw CancellationError() }
    }

    private static let finishedStates = FlowRequestState.finished.map { "'\($0.rawValue)'" }.sorted().joined(separator: ", ")

    private static let historyColumns = """
        id, source, state, raw_text, polished_text, delivered_text, selection_original, \
        audio_rel_path, app_bundle_id, app_name, tone_id, asr_model, polish_model, \
        polish_skipped_reason, semantic_guard_triggered, error_code, error_message, \
        duration_ms, asr_ms, polish_ms, word_count, pinned, created_at, updated_at, deleted_at
        """

    /// Every retained row whose text, app or failure mentions `query`, newest first.
    func searchHistory(_ query: String, limit: Int = 250) -> [HistoryItem] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return listHistory(limit: limit) }
        // Every word has to be somewhere in the item, in any order, as in the search of notes.
        let patterns = query.split(whereSeparator: \.isWhitespace).map { word in
            "%" + word.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "%", with: "\\%")
                .replacingOccurrences(of: "_", with: "\\_") + "%"
        }
        let columns = ["raw_text", "delivered_text", "polished_text", "app_name", "error_message"]
        let match = "(" + columns.map { "\($0) LIKE ? ESCAPE '\\'" }.joined(separator: " OR ") + ")"
        let params: [Any?] = patterns.flatMap { Array(repeating: $0, count: columns.count) } + [limit]
        return lock.withLock {
            let rows = (try? queryRowsLocked(
                """
                SELECT \(Self.historyColumns)
                FROM history_items
                WHERE deleted_at IS NULL AND \(patterns.map { _ in match }.joined(separator: " AND "))
                ORDER BY created_at DESC LIMIT ?
                """,
                params: params
            )) ?? []
            return rows.compactMap(Self.decodeHistoryRow)
        }
    }

    public func listHistory(limit: Int = 200, includeDeleted: Bool = false) -> [HistoryItem] {
        lock.withLock {
            let whereClause = includeDeleted ? "" : "WHERE deleted_at IS NULL"
            let rows = (try? queryRowsLocked(
                """
                SELECT \(Self.historyColumns)
                FROM history_items \(whereClause)
                ORDER BY created_at DESC LIMIT ?
                """,
                params: [limit]
            )) ?? []
            return rows.compactMap(Self.decodeHistoryRow)
        }
    }

    /// Whether a dictation was finished at or after this time.
    func hasDictation(since date: Date) -> Bool {
        lock.withLock {
            return ((try? queryIntLocked("SELECT EXISTS(SELECT 1 FROM history_items WHERE updated_at >= ? AND deleted_at IS NULL AND state IN (\(Self.finishedStates)))",
                                         params: [date.timeIntervalSince1970])) ?? 0) == 1
        }
    }

    /// Every deletion marker still inside the retention window, however old the dictation was.
    func listDeletedHistory(now: Date = Date()) -> [HistoryItem] {
        let cutoff = now.addingTimeInterval(-Double(Self.historyRetentionDays) * 86400)
        return lock.withLock {
            let rows = (try? queryRowsLocked(
                "SELECT \(Self.historyColumns) FROM history_items WHERE deleted_at >= ? ORDER BY created_at DESC",
                params: [cutoff.timeIntervalSince1970]
            )) ?? []
            return rows.compactMap(Self.decodeHistoryRow)
        }
    }

    /// Every recording that waits for the person, however old.
    func historyNeedingAttention() -> [HistoryItem] {
        lock.withLock {
            ((try? queryRowsLocked(
                """
                SELECT \(Self.historyColumns) FROM history_items
                WHERE deleted_at IS NULL AND \(Self.notPendingDelete) AND state IN (?, ?) ORDER BY created_at DESC
                """,
                params: [FlowRequestState.failedRetryable.rawValue, FlowRequestState.insertionUncertain.rawValue]
            )) ?? []).compactMap(Self.decodeHistoryRow)
        }
    }

    public func historyItem(id: String) -> HistoryItem? {
        lock.withLock {
            let rows = (try? queryRowsLocked(
                """
                SELECT \(Self.historyColumns)
                FROM history_items
                WHERE id = ?
                LIMIT 1
                """,
                params: [id]
            )) ?? []
            return rows.first.flatMap(Self.decodeHistoryRow)
        }
    }

    public func listRetryableHistory(limit: Int = 50) -> [HistoryItem] {
        lock.withLock {
            let rows = (try? queryRowsLocked(
                """
                SELECT \(Self.historyColumns)
                FROM history_items
                WHERE deleted_at IS NULL AND state = 'failed_retryable' AND audio_rel_path IS NOT NULL
                      AND \(Self.notPendingDelete)
                ORDER BY created_at DESC LIMIT ?
                """,
                params: [limit]
            )) ?? []
            return rows.compactMap(Self.decodeHistoryRow)
        }
    }

    /// Ends one unfinished row right now with its audio kept, for an app that is about to be
    /// suspended or a dictation the person stopped.
    /// With `afterFailure` an attempt that has already failed is meant instead, so that nothing sends it again by itself.
    func markStopped(id: String, _ reason: StopReason, afterFailure: Bool = false) throws {
        let states = afterFailure ? "'failed_retryable'" : "'transcribing', 'polishing'"
        try lock.withLock {
            try runLocked(
                """
                UPDATE history_items
                SET state = ?, error_code = ?, error_message = ?, updated_at = ?
                WHERE id = ? AND state IN (\(states)) AND deleted_at IS NULL
                      AND audio_rel_path IS NOT NULL
                """,
                params: [reason.state.rawValue, reason.code, reason.message, Date().timeIntervalSince1970, id]
            )
        }
    }

    /// Why processing ended early with the recording kept.
    enum StopReason: Equatable, Sendable {
        /// A timeout, or the app closed. It is a failure, and may be tried again without asking.
        case interrupted
        /// The person cancelled it. It waits in History and is never sent unasked.
        case cancelled(onMac: Bool)

        var state: FlowRequestState { self == .interrupted ? .failedRetryable : .cancelled }
        var code: String { self == .interrupted ? "interrupted" : HistoryItem.cancelledCode }
        /// The audio never syncs, so the words name the device that has it. They show on both.
        var message: String {
            switch self {
            case .interrupted: FlowDatabase.interruptedMessage
            case .cancelled(let onMac):
                "Cancelled before it finished. The \(onMac ? "Mac" : "iPhone") keeps the recording for 14 days."
            }
        }
    }

    /// When a recording found without its record was last changed: before everything else.
    static let foundRecordingTime = Date(timeIntervalSince1970: 0)
    static let interruptedMessage = "This dictation was interrupted before it finished. Retry to transcribe the saved audio."

    /// Rows and audio files left behind by a capture that never finished become retryable.
    /// Pass a zero grace only when nothing can be recording, such as at Mac launch.
    public func recoverInterruptedRecordings(grace: TimeInterval = FlowDatabase.orphanRecordingGrace) throws {
        let now = Date()
        try lock.withLock { try recoverInterruptedRowsLocked(now: now, grace: grace) }
        adoptOrphanRecordings(olderThan: now.addingTimeInterval(-grace))
    }

    private func recoverInterruptedRowsLocked(now: Date, grace: TimeInterval) throws {
        try runLocked(
            """
            UPDATE history_items
            SET state = 'failed_retryable', error_code = 'interrupted', error_message = ?, updated_at = ?
            WHERE state IN ('transcribing', 'polishing') AND deleted_at IS NULL
                  AND audio_rel_path IS NOT NULL AND updated_at <= ?
            """,
            params: [Self.interruptedMessage, now.timeIntervalSince1970, now.timeIntervalSince1970 - grace]
        )
    }

    func softDeleteHistory(id: String) throws {
        let now = Date().timeIntervalSince1970
        var audioRel: String?
        try transaction {
            let rows = try queryRowsLocked("SELECT audio_rel_path FROM history_items WHERE id = ?", params: [id])
            audioRel = rows.first?.first as? String
            try runLocked("DELETE FROM pending_deletes WHERE id = ?", params: [id])
            // What is left is only a marker that tells other devices to delete it too.
            try runLocked(
                """
                UPDATE history_items SET deleted_at = ?, updated_at = MAX(?, updated_at + 0.001), audio_rel_path = NULL,
                    raw_text = '', polished_text = '', delivered_text = '', selection_original = NULL, error_message = NULL
                WHERE id = ?
                """,
                params: [now, now, id]
            )
        }
        if let audioRel {
            try? FileManager.default.removeItem(at: recordingsDirectory.appendingPathComponent(audioRel))
        }
    }

    // MARK: - Vocabulary & Snippets

    // A correction belongs to its heard form. Different aliases can point to one spelling.
    private static func libraryKey(wrong: String, correct: String) -> String {
        let heard = wrong.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = heard.isEmpty ? "word:" + correct.trimmingCharacters(in: .whitespacesAndNewlines) : "alias:" + heard
        return value.lowercased().precomposedStringWithCanonicalMapping
    }

    public func saveLibraryWord(_ word: String, replacing wrong: String = "") throws {
        _ = try writeLibraryWord(word, replacing: wrong, migrating: false)
    }

    /// Import the keyboard's old local list without treating it as a new user edit.
    /// Returns true only if this device wrote a new entry that needs to sync.
    @discardableResult
    public func migrateLibraryWord(_ word: String) throws -> Bool {
        try writeLibraryWord(word, replacing: "", migrating: true)
    }

    private func writeLibraryWord(_ word: String, replacing wrong: String, migrating: Bool) throws -> Bool {
        let spelling = word.trimmingCharacters(in: .whitespacesAndNewlines)
        let heard = wrong.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spelling.isEmpty else { throw FlowDatabaseError.stepFailed("Enter a spelling.") }
        let key = Self.libraryKey(wrong: heard, correct: spelling)
        return try transaction {
            let entries = try vocabularyLocked()
            if migrating && entries.contains(where: {
                $0.correct.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == spelling.lowercased()
            }) { return false }
            let existing = entries.filter {
                Self.libraryKey(wrong: $0.wrong, correct: $0.correct) == key
            }.max { $0.updatedAt < $1.updatedAt }
            // Independently added words merge by ID in the existing encrypted vault.
            let id = "library-" + Data(SHA256.hash(data: Data(key.utf8))).base64EncodedString()
            var entry = existing ?? VocabEntry(id: id, wrong: heard, correct: spelling)
            entry.wrong = heard
            entry.correct = spelling
            entry.deletedAt = nil
            // An unseen remote deletion or spelling edit must outrank a legacy import.
            if migrating { entry.updatedAt = Date(timeIntervalSince1970: 0) }
            else if let existing { entry.updatedAt = max(Date(), existing.updatedAt.addingTimeInterval(0.001)) }
            try upsertVocabularyLocked(entry, onlyIfNewer: true)
            return true
        }
    }

    public func removeLibraryEntry(_ entry: VocabEntry) throws {
        try transaction {
            guard var current = Self.activeVocabulary(try vocabularyLocked()).first(where: { $0.id == entry.id }),
                  current == entry else {
                throw FlowDatabaseError.stepFailed("This word changed. Refresh the library and try again.")
            }
            // Advance at least one vault timestamp tick even for immediate add/delete.
            current.updatedAt = max(Date(), current.updatedAt.addingTimeInterval(0.001))
            current.deletedAt = current.updatedAt
            try upsertVocabularyLocked(current, onlyIfNewer: true)
        }
    }

    public func personalWords(limit: Int) -> [String] {
        guard limit > 0 else { return [] }
        var seen = Set<String>()
        var words: [String] = []
        for entry in listVocabulary() {
            let word = entry.correct.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !word.isEmpty, seen.insert(word.lowercased()).inserted else { continue }
            words.append(word)
            if words.count == limit { break }
        }
        return words
    }

    public func listVocabulary(includeDeleted: Bool = false) -> [VocabEntry] {
        let entries = lock.withLock { (try? vocabularyLocked()) ?? [] }
        // Preserve legacy IDs in snapshots. A newer deletion also hides older copies
        // imported with random IDs, even if they arrive on a later sync.
        return includeDeleted ? entries : Self.activeVocabulary(entries)
    }

    private static func activeVocabulary(_ entries: [VocabEntry]) -> [VocabEntry] {
        var latest: [String: VocabEntry] = [:]
        for entry in entries {
            let key = Self.libraryKey(wrong: entry.wrong, correct: entry.correct)
            if let previous = latest[key], previous.updatedAt > entry.updatedAt ||
                (previous.updatedAt == entry.updatedAt && previous.deletedAt != nil) { continue }
            latest[key] = entry
        }
        let active = Set(latest.values.filter { $0.deletedAt == nil }.map(\.id))
        return entries.filter { active.contains($0.id) }
    }

    private func vocabularyLocked() throws -> [VocabEntry] {
        let rows = try queryRowsLocked(
            "SELECT id, wrong, correct, phonetic_hint, starred, updated_at, deleted_at FROM vocabulary_items ORDER BY starred DESC, correct COLLATE NOCASE ASC, id"
        )
        return rows.map { r in
            VocabEntry(
                id: r[0] as? String ?? "",
                wrong: r[1] as? String ?? "",
                correct: r[2] as? String ?? "",
                phoneticHint: r[3] as? String ?? "",
                starred: (r[4] as? Int64 ?? 0) != 0,
                updatedAt: Date(timeIntervalSince1970: r[5] as? Double ?? 0),
                deletedAt: (r[6] as? Double).map { Date(timeIntervalSince1970: $0) }
            )
        }
    }

    public func upsertVocabulary(_ entry: VocabEntry) throws {
        try upsertVocabulary(entry, onlyIfNewer: false)
    }

    func upsertVocabulary(_ entry: VocabEntry, onlyIfNewer: Bool) throws {
        try lock.withLock { try upsertVocabularyLocked(entry, onlyIfNewer: onlyIfNewer) }
    }

    /// One disk commit per import. A failed batch leaves no partial rows to duplicate on retry.
    public func importVocabulary(_ entries: [VocabEntry]) throws {
        guard !entries.isEmpty else { return }
        try transaction {
            for entry in entries { try upsertVocabularyLocked(entry, onlyIfNewer: false) }
        }
    }

    private func upsertVocabularyLocked(_ entry: VocabEntry, onlyIfNewer: Bool) throws {
        try runLocked(
            """
            INSERT INTO vocabulary_items (id, wrong, correct, phonetic_hint, starred, updated_at, deleted_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                wrong = excluded.wrong, correct = excluded.correct, phonetic_hint = excluded.phonetic_hint,
                starred = excluded.starred, updated_at = MAX(excluded.updated_at, CASE WHEN ? THEN 0 ELSE vocabulary_items.updated_at + 0.001 END), deleted_at = excluded.deleted_at
            WHERE ? = 0 OR excluded.updated_at > vocabulary_items.updated_at
               OR (excluded.updated_at = vocabulary_items.updated_at AND excluded.deleted_at IS NOT NULL
                   AND vocabulary_items.deleted_at IS NULL)
            """,
            params: [entry.id, entry.wrong, entry.correct, entry.phoneticHint, entry.starred ? 1 : 0, entry.updatedAt.timeIntervalSince1970, entry.deletedAt?.timeIntervalSince1970, onlyIfNewer ? 1 : 0, onlyIfNewer ? 1 : 0]
        )
    }

    public func listSnippets(includeDeleted: Bool = false) -> [SnippetEntry] {
        (try? readSnippets(includeDeleted: includeDeleted)) ?? []
    }

    /// For a caller that must tell an empty library from one that could not be read.
    public func readSnippets(includeDeleted: Bool = false) throws -> [SnippetEntry] {
        try lock.withLock {
            let whereClause = includeDeleted ? "" : "WHERE deleted_at IS NULL"
            return try queryRowsLocked(
                "SELECT id, trigger_phrase, expansion, starred, updated_at, deleted_at, sensitive, templates_enabled, quick_text FROM snippet_items \(whereClause) ORDER BY starred DESC, trigger_phrase COLLATE NOCASE ASC"
            ).map(Self.snippetFromRow)
        }
    }

    /// Goes up with every snippet this process writes, by hand, by import or by sync. A caller that keeps the
    /// snippets in memory reads them again when it changes.
    public var snippetVersion: Int { lock.withLock { snippetWrites } }

    // Include disabled live entries in the collision check. A single statement
    // sees a consistent snapshot even when another connection edits the library.
    private static let quickTextPredicate = """
        s.trigger_key = ? AND s.deleted_at IS NULL AND s.quick_text = 1
        AND NOT EXISTS (
            SELECT 1 FROM snippet_items AS other
            WHERE other.trigger_key = s.trigger_key AND other.deleted_at IS NULL AND other.id != s.id
        )
        """

    public func quickTextMatch(in text: String) -> TypedSnippetMatch? {
        guard let boundary = SnippetExpansion.quickBoundary(in: text) else { return nil }
        let key = SnippetCSV.normalizedTrigger(boundary.trigger)
        return lock.withLock {
            guard let rows = try? queryRowsLocked("""
                SELECT s.id, s.trigger_phrase, s.expansion, s.starred, s.updated_at, s.deleted_at,
                       s.sensitive, s.templates_enabled, s.quick_text
                FROM snippet_items AS s WHERE \(Self.quickTextPredicate) LIMIT 1
                """, params: [key]), let row = rows.first else { return nil }
            return SnippetExpansion.quickResult(boundary, entry: Self.snippetFromRow(row), now: Date())
        }
    }

    public func upsertSnippet(_ entry: SnippetEntry) throws {
        try upsertSnippet(entry, onlyIfNewer: false)
    }

    /// The stored row, also one that was deleted.
    private func storedSnippetLocked(_ id: String) throws -> SnippetEntry? {
        try queryRowsLocked("SELECT id, trigger_phrase, expansion, starred, updated_at, deleted_at, sensitive, templates_enabled, quick_text FROM snippet_items WHERE id = ?",
                            params: [id]).first.map(Self.snippetFromRow)
    }

    /// Saves an edit on top of what is stored at this moment. Returns false, writing nothing, when the person
    /// has to choose. `overriding` is their choice for their own version.
    func saveSnippet(_ draft: SnippetDraft, overriding: Bool) throws -> Bool {
        try transaction {
            let row = try storedSnippetLocked(draft.original.id)
            let stored = row?.deletedAt == nil ? row : nil
            guard var entry = overriding ? draft.overriding(stored) : draft.merged(onto: stored) else { return false }
            entry.updatedAt = max(Date(), row?.updatedAt.addingTimeInterval(0.001) ?? .distantPast)
            entry.deletedAt = nil
            try upsertSnippetLocked(entry, onlyIfNewer: false)
            return true
        }
    }

    /// Returns false, leaving it alone, when it is not the version the person deleted.
    func deleteSnippet(ifUnchanged shown: SnippetEntry) throws -> Bool {
        try transaction {
            guard var entry = try storedSnippetLocked(shown.id), entry.deletedAt == nil else { return true }
            guard entry == shown else { return false }
            entry.updatedAt = max(Date(), entry.updatedAt.addingTimeInterval(0.001))
            entry.deletedAt = entry.updatedAt
            try upsertSnippetLocked(entry, onlyIfNewer: false)
            return true
        }
    }

    func upsertSnippet(_ entry: SnippetEntry, onlyIfNewer: Bool) throws {
        try lock.withLock { try upsertSnippetLocked(entry, onlyIfNewer: onlyIfNewer) }
    }

    private func upsertSnippetLocked(_ entry: SnippetEntry, onlyIfNewer: Bool) throws {
            snippetWrites += 1
            try runLocked(
                """
                INSERT INTO snippet_items (id, trigger_phrase, expansion, starred, updated_at, deleted_at, sensitive, templates_enabled, quick_text, trigger_key)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    trigger_phrase = excluded.trigger_phrase, expansion = excluded.expansion,
                    starred = excluded.starred, updated_at = MAX(excluded.updated_at, CASE WHEN ? THEN 0 ELSE snippet_items.updated_at + 0.001 END), deleted_at = excluded.deleted_at,
                    sensitive = excluded.sensitive, templates_enabled = excluded.templates_enabled, quick_text = excluded.quick_text,
                    trigger_key = excluded.trigger_key
                WHERE ? = 0 OR excluded.updated_at > snippet_items.updated_at
                """,
                params: [entry.id, entry.trigger, entry.expansion, entry.starred ? 1 : 0, entry.updatedAt.timeIntervalSince1970, entry.deletedAt?.timeIntervalSince1970, entry.sensitive == true ? 1 : 0, entry.templatesEnabled == true ? 1 : 0, entry.quickText == true ? 1 : 0, SnippetCSV.normalizedTrigger(entry.trigger), onlyIfNewer ? 1 : 0, onlyIfNewer ? 1 : 0]
            )
    }

    /// Commit a reviewed import as one transaction. Reject stale previews and trigger collisions.
    func importSnippets(_ entries: [SnippetEntry], expected: [SnippetEntry]) throws {
        guard !entries.isEmpty else { return }
        try transaction {
            let rows = try queryRowsLocked("SELECT id, trigger_phrase, expansion, starred, updated_at, deleted_at, sensitive, templates_enabled, quick_text FROM snippet_items WHERE deleted_at IS NULL")
            let current = rows.map(Self.snippetFromRow)
            let before = Dictionary(uniqueKeysWithValues: expected.filter { $0.deletedAt == nil }.map { ($0.id, $0) })
            let actual = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
            guard before == actual else { throw FlowDatabaseError.stepFailed("Library changed. Preview the import again.") }
            var final = actual
            for entry in entries { final[entry.id] = entry }
            for entry in entries {
                let trigger = SnippetCSV.normalizedTrigger(entry.trigger)
                guard !trigger.isEmpty, !entry.expansion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !final.values.contains(where: { $0.id != entry.id && SnippetCSV.normalizedTrigger($0.trigger) == trigger }) else {
                    throw FlowDatabaseError.stepFailed("Import contains an invalid or duplicate trigger.")
                }
            }
            for entry in entries { try upsertSnippetLocked(entry, onlyIfNewer: false) }
        }
    }

    private static func snippetFromRow(_ r: [Any?]) -> SnippetEntry {
        SnippetEntry(id: r[0] as? String ?? "", trigger: r[1] as? String ?? "",
                     expansion: r[2] as? String ?? "", starred: (r[3] as? Int64 ?? 0) != 0,
                     updatedAt: Date(timeIntervalSince1970: r[4] as? Double ?? 0),
                     deletedAt: (r[5] as? Double).map { Date(timeIntervalSince1970: $0) },
                     sensitive: (r[6] as? Int64 ?? 0) != 0,
                     templatesEnabled: (r[7] as? Int64 ?? 0) != 0,
                     quickText: (r[8] as? Int64 ?? 0) != 0)
    }

    // MARK: - Vault import

    /// Newer rows from another device, written together. One damaged write leaves nothing half done.
    func importSnapshot(_ snapshot: SyncSnapshot) throws {
        try transaction {
            for v in snapshot.vocabulary { try upsertVocabularyLocked(v, onlyIfNewer: true) }
            for s in snapshot.snippets { try upsertSnippetLocked(s, onlyIfNewer: true) }
            for t in snapshot.tones where !ToneProfile.differing.contains(t.id) { try upsertTone(t, onlyIfNewer: true) }
            for a in snapshot.styleArrangements ?? [] { try arrange(a) }
            for m in snapshot.appToneMappings { try upsertAppToneMapping(m, onlyIfNewer: true) }
            for t in snapshot.transforms { try upsertTransform(t, onlyIfNewer: true) }
            try adoptOldWritingSettings()
            try releaseDeletedStyles(announce: true)
            for n in snapshot.notes { try upsertNoteLocked(n, onlyIfNewer: true) }
            for h in snapshot.recentHistory { try upsertHistoryLocked(h, preservingDeletion: false, onlyIfNewer: true) }
            let formatter = ISO8601DateFormatter()
            if let expires = snapshot.iphoneProfileExpiresAt,
               expires > (getSetting("iphone_profile_expires_at").flatMap { formatter.date(from: $0) } ?? .distantPast) {
                try runLocked("INSERT OR REPLACE INTO kv_settings (key, value) VALUES ('iphone_profile_expires_at', ?)",
                              params: [formatter.string(from: expires)])
            }
        }
    }

    // MARK: - Cleanup Styles, App Mappings & Notes

    /// Cleanup styles, in the order people see them.
    public func listTones(includeDeleted: Bool = false) -> [ToneProfile] {
        let rows = lock.withLock {
            (try? queryRowsLocked(
                """
                SELECT id, name, instructions, is_built_in, updated_at, deleted_at,
                       summary, freedom, example_before, example_after, position, is_hidden, for_selections
                FROM tone_profiles \(includeDeleted ? "" : "WHERE deleted_at IS NULL")
                """
            )) ?? []
        }
        return ToneProfile.inOrder(rows.map { r -> ToneProfile in
            let id = r[0] as? String ?? ""
            return ToneProfile(
                id: id,
                name: r[1] as? String ?? "",
                instructions: r[2] as? String ?? "",
                isBuiltIn: (r[3] as? Int64 ?? 0) != 0,
                updatedAt: Date(timeIntervalSince1970: r[4] as? Double ?? 0),
                deletedAt: (r[5] as? Double).map { Date(timeIntervalSince1970: $0) },
                summary: r[6] as? String,
                freedom: (r[7] as? String).flatMap(StyleFreedom.init(rawValue:)),
                exampleBefore: r[8] as? String,
                exampleAfter: r[9] as? String,
                position: r[10] as? Double,
                isHidden: (r[11] as? Int64).map { $0 != 0 },
                isForSelections: (r[12] as? Int64).map { $0 != 0 }
            ).filled(from: ToneProfile.original(id: id))
        }.filter { !$0.isHeldBack })
    }

    func listStyleArrangements() -> [StyleArrangement] {
        lock.withLock {
            let rows = (try? queryRowsLocked("SELECT id, position, is_hidden, arranged_at FROM tone_profiles WHERE arranged_at IS NOT NULL")) ?? []
            return rows.map { r in
                StyleArrangement(id: r[0] as? String ?? "", position: r[1] as? Double, isHidden: (r[2] as? Int64).map { $0 != 0 },
                                 updatedAt: Date(timeIntervalSince1970: r[3] as? Double ?? 0))
            }
        }
    }

    /// Moves or hides a style, unless it was moved or hidden later than this.
    /// The person's own change always counts, also after one from a device whose clock is ahead.
    func arrange(_ style: StyleArrangement, isOwnChange: Bool = false) throws {
        try lock.withLock {
            try runLocked("""
                UPDATE tone_profiles SET position = ?, is_hidden = ?, arranged_at = MAX(?, CASE WHEN ? THEN COALESCE(arranged_at, 0) + 0.001 ELSE 0 END)
                WHERE id = ? AND (? OR COALESCE(arranged_at, 0) < ?)
                """,
                          params: [style.position, style.isHidden.map { $0 ? 1 : 0 }, style.updatedAt.timeIntervalSince1970, isOwnChange ? 1 : 0,
                                   style.id, isOwnChange ? 1 : 0, style.updatedAt.timeIntervalSince1970])
        }
    }

    public func upsertTone(_ tone: ToneProfile) throws {
        try upsertTone(tone, onlyIfNewer: false)
    }

    /// An older version sends a style without the newer fields. Those keep what is stored here.
    func upsertTone(_ tone: ToneProfile, onlyIfNewer: Bool) throws {
        try lock.withLock {
            try runLocked(
                """
                INSERT INTO tone_profiles (id, name, instructions, is_built_in, updated_at, deleted_at,
                                           summary, freedom, example_before, example_after, position, is_hidden, for_selections, arranged_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    name = excluded.name, instructions = excluded.instructions,
                    is_built_in = excluded.is_built_in, updated_at = MAX(excluded.updated_at, CASE WHEN ? THEN 0 ELSE tone_profiles.updated_at + 0.001 END), deleted_at = excluded.deleted_at,
                    summary = COALESCE(excluded.summary, summary), freedom = COALESCE(excluded.freedom, freedom),
                    example_before = COALESCE(excluded.example_before, example_before),
                    example_after = COALESCE(excluded.example_after, example_after),
                    arranged_at = CASE WHEN COALESCE(excluded.position, position) IS position AND COALESCE(excluded.is_hidden, is_hidden) IS is_hidden
                                       THEN arranged_at ELSE excluded.arranged_at END,
                    position = COALESCE(excluded.position, position), is_hidden = COALESCE(excluded.is_hidden, is_hidden),
                    for_selections = COALESCE(excluded.for_selections, for_selections)
                WHERE ? = 0 OR excluded.updated_at > tone_profiles.updated_at
                """,
                params: [tone.id, tone.name, tone.instructions, tone.isBuiltIn ? 1 : 0, tone.updatedAt.timeIntervalSince1970, tone.deletedAt?.timeIntervalSince1970,
                         tone.summary, tone.freedom?.rawValue, tone.exampleBefore, tone.exampleAfter, tone.position, tone.isHidden.map { $0 ? 1 : 0 },
                         tone.isForSelections.map { $0 ? 1 : 0 },
                         tone.position == nil && tone.isHidden == nil ? nil : tone.updatedAt.timeIntervalSince1970,
                         onlyIfNewer ? 1 : 0, onlyIfNewer ? 1 : 0]
            )
            // An older version stored this style without the newer fields. A copy that has them fills the gaps,
            // also when both were changed at the same time or this one is older.
            guard onlyIfNewer else { return }
            // An old edit does not get the freedom of the style that ships now.
            let freedom = tone.isAsShipped && ToneProfile.rewriting.contains(tone.id) ? listTones(includeDeleted: true).first { $0.id == tone.id }?.freedom ?? tone.freedom : tone.freedom
            try runLocked(
                """
                UPDATE tone_profiles SET summary = COALESCE(summary, ?), freedom = COALESCE(freedom, ?),
                    example_before = COALESCE(example_before, ?), example_after = COALESCE(example_after, ?),
                    for_selections = COALESCE(for_selections, ?)
                WHERE id = ? AND (updated_at = ? OR freedom IS NULL)
                """,
                params: [tone.summary, freedom?.rawValue, tone.exampleBefore, tone.exampleAfter,
                         tone.isForSelections.map { $0 ? 1 : 0 }, tone.id,
                         tone.updatedAt.timeIntervalSince1970]
            )
        }
    }

    /// Turns cleanup strengths and transforms from before styles into styles. Runs at every launch and
    /// after every sync, and does nothing once they are converted. Call it
    /// inside a transaction.
    func adoptOldWritingSettings(onPhone: Bool = FlowDatabase.isPhone) throws {
        for transform in listTransforms(includeDeleted: true) {
            if transform.deletedAt != nil, ToneProfile.original(id: transform.id) != nil {
                // Only hidden, so it can be shown again. As a style with text it would come back as a tone on a device with the last version.
                let position = listStyleArrangements().first { $0.id == transform.id }?.position
                try arrange(StyleArrangement(id: transform.id, position: position, isHidden: true, updatedAt: transform.updatedAt))
            } else if let style = ToneProfile(adopting: transform) {
                try upsertTone(style, onlyIfNewer: true)
            }
        }

        let prefix = "writing.profile."
        let global = prefix + "global"
        var profiles: [String: WritingProfile] = [:]
        for row in try queryRowsLocked("SELECT key, value FROM kv_settings WHERE key LIKE 'writing.profile.%'") {
            guard let key = row[0] as? String, let value = row[1] as? String else { continue }
            profiles[key] = try? JSONDecoder().decode(WritingProfile.self, from: Data(value.utf8))
        }
        // The stored strengths stay, because the last version reads them if somebody goes back to it.
        let converted = convertedStrengths
        func isNew(_ key: String) -> Bool { profiles[key].map { $0.strength != converted[key] } ?? false }
        guard profiles.contains(where: { $1.strength != .legacy && isNew($0) }) else { return }

        let everywhere = profiles[global]?.strength ?? .legacy
        if everywhere != .legacy, isNew(global) {
            for place in onPhone ? [StylePlace.keyboard, .notes] : [.mac] {
                try saveSetting(combinedStyle(defaultStyleID(for: place), everywhere), as: place.rawValue)
            }
            if !onPhone { try saveSetting(combinedStyle(ToneProfile.automaticID, everywhere), as: Self.shippedAppsStyle) }
        }
        // App defaults belong to the Mac. They sync, so a phone never rewrites them.
        if !onPhone {
            let mappings = listAppToneMappings()
            let own = Dictionary(uniqueKeysWithValues: profiles.filter { $0.key.hasPrefix(prefix + "app.") }
                .map { (String($0.key.dropFirst((prefix + "app.").count)), $0.value.strength) })
            func isNewFor(_ bundle: String) -> Bool { isNew(own[bundle] == nil ? global : prefix + "app." + bundle) }
            for var mapping in mappings where isNewFor(mapping.bundleID.lowercased()) {
                let strength = own[mapping.bundleID.lowercased()]
                if mapping.isShipped {
                    // Nobody chose this entry. Only a strength of its own makes it a choice, tuned to the app as before.
                    guard let strength, strength != everywhere else { continue }
                    mapping.toneID = try combinedStyle(ToneProfile.automaticID, strength)
                    mapping.updatedAt = Date()
                } else {
                    let style = try combinedStyle(mapping.toneID, strength ?? everywhere)
                    guard style != mapping.toneID else { continue }
                    mapping.toneID = style
                    // Newer than the other device's copy, and still a choice from before styles.
                    mapping.updatedAt += 0.001
                }
                try upsertAppToneMapping(mapping)
            }
            // An app with a strength of its own but no tone.
            for (bundle, strength) in own where isNewFor(bundle) && !mappings.contains(where: { $0.bundleID.lowercased() == bundle }) {
                guard strength != everywhere else { continue }
                let name = bundle.split(separator: ".").last.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? bundle
                // "Default" deleted the entry. It comes back as it was, so the app never has two.
                var app = appChoice(for: bundle) ?? AppToneMapping(bundleID: bundle, appName: name, toneID: "")
                // Such an app had the tone its name suggests, or none. With none, the time of that choice keeps it so.
                app.updatedAt = app.deletedAt == nil || Self.kind(byName: bundle) != nil ? Date() : app.updatedAt + 0.001
                app.deletedAt = nil
                app.toneID = try combinedStyle(ToneProfile.automaticID, strength)
                try upsertAppToneMapping(app)
            }
        }
        try rememberConverted(profiles.mapValues(\.strength))
    }

    /// The id of the style that does what this tone and strength did together.
    private func combinedStyle(_ toneID: String, _ strength: CleanupStrength) throws -> String {
        guard let tone = listTones().first(where: { $0.id == toneID }) ?? ToneProfile.original(id: ToneProfile.automaticID) else { return toneID }
        let style = ToneProfile.combining(tone, with: strength)
        if !style.isBuiltIn { try upsertTone(style, onlyIfNewer: true) }
        // Deleted on the other device, it stays deleted, and the tone counts alone.
        return listTones(includeDeleted: true).contains { $0.id == style.id && $0.deletedAt != nil } ? toneID : style.id
    }

    private static let strengthsConverted = "style_strengths_converted"

    /// The cleanup strengths that are styles now, by the setting that still holds them.
    var convertedStrengths: [String: CleanupStrength] {
        getSetting(Self.strengthsConverted).flatMap { try? JSONDecoder().decode([String: CleanupStrength].self, from: Data($0.utf8)) } ?? [:]
    }

    /// Call it inside a transaction.
    func rememberConverted(_ strengths: [String: CleanupStrength]) throws {
        try saveSetting(String(decoding: JSONEncoder().encode(strengths.mapValues(\.rawValue)), as: UTF8.self), as: Self.strengthsConverted)
    }

    /// Inside a transaction, where `setSettings` cannot open its own.
    func saveSetting(_ value: String, as key: String) throws {
        try runLocked("INSERT OR REPLACE INTO kv_settings (key, value) VALUES (?, ?)", params: [key, value])
    }

    /// Moves defaults off styles that were deleted, to Automatic. A style deleted on the other device is
    /// remembered for the next dictation to mention. Call it inside a transaction.
    private func releaseDeletedStyles(announce: Bool) throws {
        let deleted = Dictionary(listTones(includeDeleted: true).filter { $0.deletedAt != nil }.map { ($0.id, $0.name) },
                                 uniquingKeysWith: { first, _ in first })
        guard !deleted.isEmpty else { return }
        var released: String?
        for place in StylePlace.allCases {
            guard let name = deleted[getSetting(place.rawValue) ?? ""] else { continue }
            try saveSetting(ToneProfile.automaticID, as: place.rawValue)
            released = name
        }
        // Only the Mac knows which app is in front, so only the Mac changes the synced app list.
        if !Self.isPhone {
            for var app in listAppToneMappings() {
                guard let name = deleted[app.toneID] else { continue }
                app.toneID = ToneProfile.automaticID
                app.updatedAt = Date()
                try upsertAppToneMapping(app)
                released = released ?? name
            }
        }
        if announce, let released { try saveSetting("“\(released)” was deleted, so Automatic is used instead.", as: Self.styleNews) }
    }

    private static let styleNews = "style_news"

    /// What a dictation should mention once: a default style that is gone.
    func takeStyleNews() -> String? {
        guard let news = getSetting(Self.styleNews), !news.isEmpty else { return nil }
        try? setSettings([Self.styleNews: ""])
        return news
    }

    /// Deletes a style on this device, where the person was just told what happens to its defaults.
    /// Returns false, leaving it alone, when it is not the version the person deleted.
    func deleteStyle(ifUnchanged shown: ToneProfile) throws -> Bool {
        try transaction {
            guard var gone = listTones().first(where: { $0.id == shown.id }) else { return true }
            guard gone == shown else { return false }
            gone.deletedAt = Date()
            gone.updatedAt = Date()
            try upsertTone(gone)
            try releaseDeletedStyles(announce: false)
            return true
        }
    }

    static var isPhone: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    public func listAppToneMappings(includeDeleted: Bool = false) -> [AppToneMapping] {
        lock.withLock {
            let whereClause = includeDeleted ? "" : "WHERE deleted_at IS NULL"
            let rows = (try? queryRowsLocked(
                "SELECT bundle_id, app_name, tone_id, updated_at, deleted_at FROM app_tone_mappings \(whereClause) ORDER BY app_name COLLATE NOCASE ASC"
            )) ?? []
            return rows.map { r in
                AppToneMapping(
                    bundleID: r[0] as? String ?? "",
                    appName: r[1] as? String ?? "",
                    toneID: r[2] as? String ?? "auto",
                    updatedAt: Date(timeIntervalSince1970: r[3] as? Double ?? 0),
                    deletedAt: (r[4] as? Double).map { Date(timeIntervalSince1970: $0) }
                )
            }
        }
    }

    /// The entry of an app, however its ID is spelled. One in use wins over a deleted one.
    func appChoice(for bundle: String) -> AppToneMapping? {
        listAppToneMappings(includeDeleted: true).filter { $0.bundleID.caseInsensitiveCompare(bundle) == .orderedSame }
            .max { ($0.deletedAt == nil ? 1 : 0, $0.updatedAt) < ($1.deletedAt == nil ? 1 : 0, $1.updatedAt) }
    }

    /// Gives an app a style of its own, in the entry it already has.
    public func setAppStyle(_ id: String, forBundleID bundle: String, named name: String) throws {
        try transaction {
            try upsertAppToneMapping(AppToneMapping(bundleID: appChoice(for: bundle)?.bundleID ?? bundle, appName: name, toneID: id))
        }
    }

    public func upsertAppToneMapping(_ mapping: AppToneMapping) throws {
        try upsertAppToneMapping(mapping, onlyIfNewer: false)
    }

    func upsertAppToneMapping(_ mapping: AppToneMapping, onlyIfNewer: Bool) throws {
        try lock.withLock {
            try runLocked(
                """
                INSERT INTO app_tone_mappings (bundle_id, app_name, tone_id, updated_at, deleted_at)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(bundle_id) DO UPDATE SET
                    app_name = excluded.app_name, tone_id = excluded.tone_id,
                    updated_at = MAX(excluded.updated_at, CASE WHEN ? THEN 0 ELSE app_tone_mappings.updated_at + 0.001 END), deleted_at = excluded.deleted_at
                WHERE ? = 0 OR excluded.updated_at > app_tone_mappings.updated_at
                """,
                params: [mapping.bundleID, mapping.appName, mapping.toneID, mapping.updatedAt.timeIntervalSince1970, mapping.deletedAt?.timeIntervalSince1970, onlyIfNewer ? 1 : 0, onlyIfNewer ? 1 : 0]
            )
        }
    }

    func listTransforms(includeDeleted: Bool = false) -> [TransformSpec] {
        lock.withLock {
            let whereClause = includeDeleted ? "" : "WHERE deleted_at IS NULL"
            let rows = (try? queryRowsLocked(
                "SELECT id, name, instruction, is_expanding, is_built_in, updated_at, deleted_at FROM transform_specs \(whereClause) ORDER BY is_built_in DESC, name COLLATE NOCASE ASC"
            )) ?? []
            return rows.map { r in
                TransformSpec(
                    id: r[0] as? String ?? "",
                    name: r[1] as? String ?? "",
                    instruction: r[2] as? String ?? "",
                    isExpanding: (r[3] as? Int64 ?? 0) != 0,
                    isBuiltIn: (r[4] as? Int64 ?? 0) != 0,
                    updatedAt: Date(timeIntervalSince1970: r[5] as? Double ?? 0),
                    deletedAt: (r[6] as? Double).map { Date(timeIntervalSince1970: $0) }
                )
            }
        }
    }

    func upsertTransform(_ spec: TransformSpec) throws {
        try upsertTransform(spec, onlyIfNewer: false)
    }

    func upsertTransform(_ spec: TransformSpec, onlyIfNewer: Bool) throws {
        try lock.withLock {
            try runLocked(
                """
                INSERT INTO transform_specs (id, name, instruction, is_expanding, is_built_in, updated_at, deleted_at)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    name = excluded.name, instruction = excluded.instruction,
                    is_expanding = excluded.is_expanding, is_built_in = excluded.is_built_in,
                    updated_at = MAX(excluded.updated_at, CASE WHEN ? THEN 0 ELSE transform_specs.updated_at + 0.001 END), deleted_at = excluded.deleted_at
                WHERE ? = 0 OR excluded.updated_at > transform_specs.updated_at
                """,
                params: [spec.id, spec.name, spec.instruction, spec.isExpanding ? 1 : 0, spec.isBuiltIn ? 1 : 0, spec.updatedAt.timeIntervalSince1970, spec.deletedAt?.timeIntervalSince1970, onlyIfNewer ? 1 : 0, onlyIfNewer ? 1 : 0]
            )
        }
    }

    func listNotes(includeDeleted: Bool = false) -> [QuickNote] {
        lock.withLock {
            let whereClause = includeDeleted ? "" : "WHERE deleted_at IS NULL"
            let rows = (try? queryRowsLocked(
                "SELECT id, title, body, pinned, created_at, updated_at, deleted_at FROM quick_notes \(whereClause) ORDER BY pinned DESC, updated_at DESC"
            )) ?? []
            return rows.map { r in
                QuickNote(
                    id: r[0] as? String ?? "",
                    title: r[1] as? String ?? "",
                    body: r[2] as? String ?? "",
                    pinned: (r[3] as? Int64 ?? 0) != 0,
                    createdAt: Date(timeIntervalSince1970: r[4] as? Double ?? 0),
                    updatedAt: Date(timeIntervalSince1970: r[5] as? Double ?? 0),
                    deletedAt: (r[6] as? Double).map { Date(timeIntervalSince1970: $0) }
                )
            }
        }
    }

    public func upsertNote(_ note: QuickNote) throws {
        try upsertNote(note, onlyIfNewer: false)
    }

    /// Compare and write in one SQLite statement. Another connection may have
    /// synced a newer revision or a deletion since the editor loaded its draft.
    func replaceNote(_ note: QuickNote, ifUnchanged original: QuickNote) throws -> Bool {
        guard original.id == note.id, original.deletedAt == nil else { return false }
        let note = note.withoutDeletedText()
        return try lock.withLock {
            try runLocked(
                """
                UPDATE quick_notes SET title = ?, body = ?, pinned = ?, updated_at = ?, deleted_at = ?
                WHERE id = ? AND deleted_at IS NULL AND updated_at = ?
                  AND title = ? AND body = ? AND pinned = ?
                """,
                params: [note.title, note.body, note.pinned ? 1 : 0, note.updatedAt.timeIntervalSince1970,
                         note.deletedAt?.timeIntervalSince1970, original.id, original.updatedAt.timeIntervalSince1970,
                         original.title, original.body, original.pinned ? 1 : 0]
            )
            return sqlite3_changes(db) == 1
        }
    }

    func upsertNote(_ note: QuickNote, onlyIfNewer: Bool) throws {
        try lock.withLock { try upsertNoteLocked(note, onlyIfNewer: onlyIfNewer) }
    }

    private func upsertNoteLocked(_ note: QuickNote, onlyIfNewer: Bool = false) throws {
        let note = note.withoutDeletedText()
        try runLocked(
            """
            INSERT INTO quick_notes (id, title, body, pinned, created_at, updated_at, deleted_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                title = excluded.title, body = excluded.body, pinned = excluded.pinned,
                updated_at = excluded.updated_at, deleted_at = excluded.deleted_at
            WHERE ? = 0 OR excluded.updated_at > quick_notes.updated_at
            """,
            params: [note.id, note.title, note.body, note.pinned ? 1 : 0, note.createdAt.timeIntervalSince1970, note.updatedAt.timeIntervalSince1970, note.deletedAt?.timeIntervalSince1970, onlyIfNewer ? 1 : 0]
        )
    }

    // MARK: - Statistics & Retention

    /// Reads metadata for the selected calendar days. Only legacy rows without a
    /// stored word count require delivered text. Notes are counted separately.
    public func insights(days: Int, now: Date = Date(), calendar: Calendar = .current) throws -> FlowInsights {
        let today = calendar.startOfDay(for: now)
        let span = max(1, min(days, 366))
        let start = calendar.date(byAdding: .day, value: 1 - span, to: today) ?? today
        let end = calendar.date(byAdding: .day, value: 1, to: today) ?? now
        let dates = (0..<span).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        return try loadInsights(start: start, end: end, dates: dates, today: today, calendar: calendar)
    }

    /// The same number of days just before those, up to the same time of day, so a day that is not over yet
    /// is compared fairly. `nil` when some of it is older than the history that is kept.
    func earlierInsights(days: Int, now: Date = Date(), calendar: Calendar = .current) throws -> FlowInsights? {
        guard days > 0, days * 2 <= Self.historyRetentionDays,
              let end = calendar.date(byAdding: .day, value: -days, to: now),
              let start = calendar.date(byAdding: .day, value: 1 - days, to: calendar.startOfDay(for: end)) else { return nil }
        return try loadInsights(start: start, end: end, dates: [], today: calendar.startOfDay(for: end), calendar: calendar)
    }

    private func loadInsights(start: Date, end: Date, dates: [Date], today: Date,
                              calendar: Calendar) throws -> FlowInsights {
        return try lock.withLock {
            let rows = try queryRowsLocked(
                """
                SELECT source, state, created_at, word_count, duration_ms, asr_ms, polish_ms,
                       semantic_guard_triggered, polish_skipped_reason, app_name,
                       CASE WHEN word_count <= 0 AND state = 'delivered' AND source IN ('mac', 'iphone_app', 'iphone_keyboard') THEN delivered_text END,
                       selection_original IS NOT NULL
                FROM history_items WHERE deleted_at IS NULL AND created_at >= ? AND created_at < ?
                """, params: [start.timeIntervalSince1970, end.timeIntervalSince1970])
            var result = FlowInsights()
            result.days = dates.map { FlowInsightDay(date: $0) }
            let dayIndices = Dictionary(uniqueKeysWithValues: result.days.enumerated().map { ($0.element.date, $0.offset) })
            var sourceCounts: [String: Int] = [:]
            var appCounts: [String: Int] = [:]
            for row in rows {
                guard let raw = row[0] as? String, let source = AudioSourceKind(rawValue: raw),
                      let state = row[1] as? String else { continue }
                if state == "failed_retryable" { result.failures += 1; continue }
                if state == "insertion_uncertain" { result.uncertain += 1; continue }
                if state == "saved_to_notes" { result.notes += 1; continue }
                guard state == "delivered" else { continue }
                // An AI edit of selected text is not speech, whichever device made it.
                if (row[11] as? Int64 ?? 0) != 0 { result.edits += 1; continue }
                switch source {
                case .macNote, .iPhoneNote: result.notes += 1; continue
                case .macCommand: result.edits += 1; continue
                default: break
                }
                let storedWords = Int(row[3] as? Int64 ?? 0)
                let words = storedWords > 0 ? storedWords : (row[10] as? String ?? "").split(whereSeparator: \.isWhitespace).count
                let duration = max(0, Int(row[4] as? Int64 ?? 0))
                result.dictations += 1
                result.words += words
                if duration > 0 {
                    result.speechMS += duration
                    result.timedWords += words
                }
                let processing = max(0, Int(row[5] as? Int64 ?? 0)) + max(0, Int(row[6] as? Int64 ?? 0))
                if processing > 0 {
                    result.processingMS += processing
                    result.timedRequests += 1
                }
                if (row[7] as? Int64 ?? 0) != 0 { result.guarded += 1 }
                if let reason = row[8] as? String, !reason.isEmpty { result.skippedPolish += 1 }
                sourceCounts[source.displayLabel, default: 0] += 1
                if let app = row[9] as? String, !app.isEmpty { appCounts[app, default: 0] += 1 }
                let date = Date(timeIntervalSince1970: row[2] as? Double ?? 0)
                if let index = dayIndices[calendar.startOfDay(for: date)] {
                    result.days[index].dictations += 1
                    result.days[index].words += words
                }
            }
            func groups(_ counts: [String: Int]) -> [FlowInsightGroup] {
                counts.map { FlowInsightGroup(name: $0.key, count: $0.value) }
                    .sorted { $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count }
            }
            result.sources = groups(sourceCounts)
            result.apps = groups(appCounts)
            // Streak is current across retained history, independent of the selected range.
            func hasDictation(on day: Date) throws -> Bool {
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return false }
                return try queryIntLocked(
                    """
                    SELECT EXISTS(SELECT 1 FROM history_items
                    WHERE deleted_at IS NULL AND state = 'delivered'
                    AND source IN ('mac', 'iphone_app', 'iphone_keyboard') AND selection_original IS NULL
                    AND created_at >= ? AND created_at < ?)
                    """, params: [day.timeIntervalSince1970, next.timeIntervalSince1970]) != 0
            }
            var day = today
            if try !hasDictation(on: day) {
                day = calendar.date(byAdding: .day, value: -1, to: day) ?? day
            }
            while try hasDictation(on: day) {
                result.streak += 1
                guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
                day = previous
            }
            return result
        }
    }

    /// A deletion that arrived by sync leaves this device's own recording behind until the next sweep.
    var hasAudioOfDeletedHistory: Bool {
        lock.withLock {
            ((try? queryIntLocked(
                "SELECT EXISTS(SELECT 1 FROM history_items WHERE deleted_at IS NOT NULL AND audio_rel_path IS NOT NULL)"
            )) ?? 0) != 0
        }
    }

    func runRetentionSweep(audioDays: Int = 14, historyDays: Int = FlowDatabase.historyRetentionDays) throws {
        let now = Date()
        let audioCutoff = now.addingTimeInterval(-Double(audioDays) * 86400).timeIntervalSince1970
        let historyCutoff = now.addingTimeInterval(-Double(historyDays) * 86400).timeIntervalSince1970

        var pathsToDelete: [String] = []
        try transaction {
            try recoverInterruptedRowsLocked(now: now, grace: Self.orphanRecordingGrace)
            // When the library moved from the old iPhone to the iPhone Duo, the moved records kept
            // their old dates. The move listed them in a local table, pf_transfer_keep, so that this
            // sweep does not delete them for their age. The steps that made the table are gone from
            // this repository, and the table is still on the phone: keep this exemption. Only a
            // transferred database has the table (CREATE TABLE pf_transfer_keep (id TEXT PRIMARY KEY)).
            // Never turn these exemptions into synced pins or apply them to later captures.
            let hasTransfer = try queryIntLocked(
                "SELECT COUNT(*) FROM main.sqlite_master WHERE type = 'table' AND name = 'pf_transfer_keep'"
            ) > 0
            let unmarked = hasTransfer
                ? "NOT EXISTS (SELECT 1 FROM main.pf_transfer_keep AS k WHERE k.id = history_items.id)"
                : "1"
            // A row deleted on another device takes its local audio with it.
            let audioRows = try queryRowsLocked(
                """
                SELECT id, audio_rel_path FROM history_items
                WHERE audio_rel_path IS NOT NULL AND (deleted_at IS NOT NULL OR (created_at < ?
                      AND state NOT IN ('failed_retryable', 'transcribing', 'polishing') AND \(unmarked)))
                """,
                params: [audioCutoff]
            )
            for row in audioRows {
                if let id = row[0] as? String, let rel = row[1] as? String {
                    pathsToDelete.append(rel)
                    try runLocked("UPDATE history_items SET audio_rel_path = NULL WHERE id = ?", params: [id])
                }
            }
            // A deleted row stays for a full sync window from its deletion, whenever it was made, so
            // every device hears about it. A failed row with no audio here cannot be retried here.
            try runLocked(
                """
                DELETE FROM history_items
                WHERE deleted_at < ?
                   OR (deleted_at IS NULL AND pinned = 0 AND created_at < ? AND \(unmarked)
                       AND (state NOT IN ('failed_retryable', 'transcribing', 'polishing') OR audio_rel_path IS NULL))
                """,
                params: [historyCutoff, historyCutoff]
            )
        }

        for rel in pathsToDelete {
            try? FileManager.default.removeItem(at: recordingsDirectory.appendingPathComponent(rel))
        }
        adoptOrphanRecordings(olderThan: now.addingTimeInterval(-Self.orphanRecordingGrace))
        sweepOrphanRecordings(olderThan: now.addingTimeInterval(-Self.orphanRecordingKeep))
        checkpointWAL()
    }

    /// Days of unpinned history kept on each device and in the sync vault.
    public static let historyRetentionDays = 30
    /// A recording older than this with no history row is an orphan (the app or keyboard stopped mid-capture).
    /// The grace period is well past the 234 s keyboard cap plus processing, so an active capture is never eligible.
    public static let orphanRecordingGrace: TimeInterval = 15 * 60
    /// An orphan that could not be added to History (no usable audio) is deleted only after this long,
    /// so a crash never costs speech that could still be recovered by hand.
    static let orphanRecordingKeep: TimeInterval = 7 * 86400
    /// Shorter than this is a stray tap, not speech worth showing in History.
    static let orphanMinimumAudioMS = 500

    /// Copies everything in the WAL into the main database file. The app keeps one connection open
    /// for its whole life and dictation writes only a few pages at a time, so without this the main
    /// file could lag by weeks and a plain copy of `personal-flow.db` alone would miss that history.
    /// PASSIVE never waits for a reader (the iPhone keyboard shares this file); `truncate` also
    /// empties the WAL and may wait up to the busy timeout, so it is used only when the Mac app quits.
    @discardableResult
    public func checkpointWAL(truncate: Bool = false) -> Bool {
        lock.withLock {
            sqlite3_wal_checkpoint_v2(db, nil, truncate ? SQLITE_CHECKPOINT_TRUNCATE : SQLITE_CHECKPOINT_PASSIVE, nil, nil) == SQLITE_OK
        }
    }

    /// Names (lowercased) of every recording a history row points at, or nil if history cannot be read.
    private func referencedRecordingNames() -> Set<String>? {
        lock.withLock {
            guard let rows = try? queryRowsLocked(
                "SELECT audio_rel_path FROM history_items WHERE audio_rel_path IS NOT NULL",
                params: []
            ) else { return nil }
            return Set(rows.compactMap { ($0.first as? String).map { ($0 as NSString).lastPathComponent.lowercased() } })
        }
    }

    /// WAV files with no history row, last modified before `cutoff`, with their modification dates.
    /// Fails closed: if history cannot be read this returns nothing (an empty set would make every
    /// recording look orphaned, including audio waiting for retry). Names are compared
    /// case-insensitively, so a case mismatch on APFS can never treat a referenced file as orphaned.
    private func orphanRecordings(olderThan cutoff: Date) -> [(url: URL, modified: Date)] {
        guard let referenced = referencedRecordingNames() else { return [] }
        let files = (try? FileManager.default.contentsOfDirectory(
            at: recordingsDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return files.compactMap { url in
            guard url.pathExtension.lowercased() == "wav",
                  !referenced.contains(url.lastPathComponent.lowercased()),
                  let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                  modified < cutoff else { return nil }
            return (url, modified)
        }
    }

    /// A recording with no history row is almost always speech whose app crashed or was killed
    /// before the row was written (the Mac writes the row only after recording stops, and an
    /// unfinished WAV header says it holds no audio). Each one with real audio has its header
    /// repaired and is added to History as a failed "interrupted" dictation, so Retry can
    /// transcribe it. Returns how many were added.
    @discardableResult
    func adoptOrphanRecordings(olderThan cutoff: Date) -> Int {
        var adopted = 0
        for orphan in orphanRecordings(olderThan: cutoff) {
            guard let info = WAVRepair.repairIfUnfinished(orphan.url),
                  info.durationMS >= Self.orphanMinimumAudioMS else { continue }
            #if os(iOS)
            let source: AudioSourceKind = .iPhoneKeyboard
            #else
            let source: AudioSourceKind = .macDictation
            #endif
            let item = HistoryItem(
                id: (orphan.url.deletingPathExtension().lastPathComponent).lowercased(),
                source: source,
                state: .failedRetryable,
                audioRelPath: orphan.url.lastPathComponent,
                errorCode: "interrupted",
                errorMessage: Self.interruptedMessage,
                durationMS: info.durationMS,
                createdAt: orphan.modified,
                // After a restore the other device may know this dictation. Its text or its deletion wins.
                updatedAt: Self.foundRecordingTime
            )
            // A row with this id may exist without pointing at the file (for example after
            // retention cleared its audio): never overwrite it.
            guard historyItem(id: item.id) == nil else { continue }
            if (try? upsertHistory(item)) != nil { adopted += 1 }
        }
        return adopted
    }

    /// Deletes WAV files in the recordings folder that no history row references and that are older than `cutoff`.
    func sweepOrphanRecordings(olderThan cutoff: Date) {
        for orphan in orphanRecordings(olderThan: cutoff) {
            try? FileManager.default.removeItem(at: orphan.url)
        }
    }

    // MARK: - Low-level SQLite Helpers

    private func exec(_ sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "SQLite error"
            sqlite3_free(errMsg)
            throw FlowDatabaseError.stepFailed(msg)
        }
    }

    private func runLocked(_ sql: String, params: [Any?] = []) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "prepare failed"
            throw FlowDatabaseError.prepareFailed(msg)
        }
        defer { sqlite3_finalize(stmt) }
        bind(stmt, params: params)
        let rc = sqlite3_step(stmt)
        if rc != SQLITE_DONE && rc != SQLITE_ROW {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "step failed"
            throw FlowDatabaseError.stepFailed(msg)
        }
    }

    private func queryIntLocked(_ sql: String, params: [Any?] = []) throws -> Int {
        let rows = try queryRowsLocked(sql, params: params)
        return Int(rows.first?.first as? Int64 ?? 0)
    }

    private func queryRowsLocked(_ sql: String, params: [Any?] = []) throws -> [[Any?]] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "prepare failed"
            throw FlowDatabaseError.prepareFailed(msg)
        }
        defer { sqlite3_finalize(stmt) }
        bind(stmt, params: params)

        var rows: [[Any?]] = []
        let colCount = sqlite3_column_count(stmt)
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                var row: [Any?] = []
                for idx in 0..<colCount {
                    switch sqlite3_column_type(stmt, idx) {
                    case SQLITE_INTEGER:
                        row.append(sqlite3_column_int64(stmt, idx))
                    case SQLITE_FLOAT:
                        row.append(sqlite3_column_double(stmt, idx))
                    case SQLITE_TEXT:
                        row.append(String(cString: sqlite3_column_text(stmt, idx)))
                    default:
                        row.append(nil)
                    }
                }
                rows.append(row)
            } else if rc == SQLITE_DONE {
                break
            } else {
                let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "query failed"
                throw FlowDatabaseError.stepFailed(msg)
            }
        }
        return rows
    }

    private func bind(_ stmt: OpaquePointer?, params: [Any?]) {
        for (i, value) in params.enumerated() {
            let idx = Int32(i + 1)
            switch value {
            case nil:
                sqlite3_bind_null(stmt, idx)
            case let s as String:
                sqlite3_bind_text(stmt, idx, s, -1, sqliteTransient)
            case let n as Int:
                sqlite3_bind_int64(stmt, idx, Int64(n))
            case let n as Int64:
                sqlite3_bind_int64(stmt, idx, n)
            case let d as Double:
                sqlite3_bind_double(stmt, idx, d)
            case let b as Bool:
                sqlite3_bind_int64(stmt, idx, b ? 1 : 0)
            default:
                sqlite3_bind_null(stmt, idx)
            }
        }
    }

    private static func decodeHistoryRow(_ r: [Any?]) -> HistoryItem? {
        guard let id = r[0] as? String,
              let srcRaw = r[1] as? String,
              let source = AudioSourceKind(rawValue: srcRaw),
              let stateRaw = r[2] as? String,
              let state = FlowRequestState(rawValue: stateRaw) else {
            return nil
        }
        return HistoryItem(
            id: id,
            source: source,
            state: state,
            rawText: r[3] as? String ?? "",
            polishedText: r[4] as? String ?? "",
            deliveredText: r[5] as? String ?? "",
            selectionOriginal: r[6] as? String,
            audioRelPath: r[7] as? String,
            appBundleID: r[8] as? String,
            appName: r[9] as? String,
            toneID: r[10] as? String,
            asrModel: r[11] as? String,
            polishModel: r[12] as? String,
            polishSkippedReason: r[13] as? String,
            semanticGuardTriggered: (r[14] as? Int64 ?? 0) != 0,
            errorCode: r[15] as? String,
            errorMessage: r[16] as? String,
            durationMS: Int(r[17] as? Int64 ?? 0),
            asrMS: Int(r[18] as? Int64 ?? 0),
            polishMS: Int(r[19] as? Int64 ?? 0),
            wordCount: Int(r[20] as? Int64 ?? 0),
            pinned: (r[21] as? Int64 ?? 0) != 0,
            createdAt: Date(timeIntervalSince1970: r[22] as? Double ?? 0),
            updatedAt: Date(timeIntervalSince1970: r[23] as? Double ?? 0),
            deletedAt: (r[24] as? Double).map { Date(timeIntervalSince1970: $0) }
        )
    }
}
