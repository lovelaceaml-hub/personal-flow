PRAGMA foreign_keys=OFF;
BEGIN TRANSACTION;
CREATE TABLE history_items (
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
CREATE TABLE vocabulary_items (
    id TEXT PRIMARY KEY,
    wrong TEXT NOT NULL,
    correct TEXT NOT NULL,
    phonetic_hint TEXT NOT NULL DEFAULT '',
    starred INTEGER NOT NULL DEFAULT 0,
    updated_at REAL NOT NULL,
    deleted_at REAL
);
CREATE TABLE snippet_items (
    id TEXT PRIMARY KEY,
    trigger_phrase TEXT NOT NULL,
    expansion TEXT NOT NULL,
    starred INTEGER NOT NULL DEFAULT 0,
    updated_at REAL NOT NULL,
    deleted_at REAL
, sensitive INTEGER NOT NULL DEFAULT 0, quick_text INTEGER NOT NULL DEFAULT 0, templates_enabled INTEGER NOT NULL DEFAULT 0, trigger_key TEXT);
CREATE TABLE tone_profiles (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    instructions TEXT NOT NULL,
    is_built_in INTEGER NOT NULL DEFAULT 0,
    updated_at REAL NOT NULL,
    deleted_at REAL
);
INSERT INTO tone_profiles VALUES('auto','Smart Auto','Match the natural tone of the speaker and surrounding context.',1,1.0,NULL);
INSERT INTO tone_profiles VALUES('personal','Personal','Keep a natural, warm, conversational tone with clean punctuation.',1,1.0,NULL);
INSERT INTO tone_profiles VALUES('work','Work & Direct','Write clearly, concisely, and professionally without unnecessary fluff.',1,1.0,NULL);
INSERT INTO tone_profiles VALUES('email','Email','Format as polished email prose with clear paragraph breaks.',1,1.0,NULL);
INSERT INTO tone_profiles VALUES('technical','Technical','Preserve technical terms, identifiers, camelCase/snake_case symbols, CLI flags, and file paths verbatim.',1,1.0,NULL);
INSERT INTO tone_profiles VALUES('casual','Casual','Keep it relaxed and natural for quick texting; light punctuation.',1,1.0,NULL);
CREATE TABLE app_tone_mappings (
    bundle_id TEXT PRIMARY KEY,
    app_name TEXT NOT NULL,
    tone_id TEXT NOT NULL,
    updated_at REAL NOT NULL,
    deleted_at REAL
);
INSERT INTO app_tone_mappings VALUES('com.apple.MobileSMS','Messages','casual',1760000000.0,1760000000.0);
INSERT INTO app_tone_mappings VALUES('com.tinyspeck.slackmacgap','Slack','casual',1760000000.0,1760000000.0);
INSERT INTO app_tone_mappings VALUES('net.whatsapp.WhatsApp','WhatsApp','casual',1760000000.0,1760000000.0);
INSERT INTO app_tone_mappings VALUES('com.hnc.Discord','Discord','casual',1760000000.0,1760000000.0);
INSERT INTO app_tone_mappings VALUES('com.apple.mail','Mail','email',1760000000.0,1760000000.0);
INSERT INTO app_tone_mappings VALUES('com.microsoft.Outlook','Outlook','email',1760000000.0,1760000000.0);
INSERT INTO app_tone_mappings VALUES('com.microsoft.teams2','Microsoft Teams','work',1760000000.0,1760000000.0);
INSERT INTO app_tone_mappings VALUES('com.todesktop.230313mzl4w4u92','Cursor','technical',1760000000.0,1760000000.0);
INSERT INTO app_tone_mappings VALUES('com.apple.dt.Xcode','Xcode','technical',1760000000.0,1760000000.0);
INSERT INTO app_tone_mappings VALUES('com.microsoft.VSCode','VS Code','technical',1760000000.0,1760000000.0);
INSERT INTO app_tone_mappings VALUES('com.apple.Terminal','Terminal','technical',1760000000.0,1760000000.0);
INSERT INTO app_tone_mappings VALUES('com.googlecode.iterm2','iTerm2','technical',1760000000.0,1760000000.0);
INSERT INTO app_tone_mappings VALUES('dev.warp.Warp-Stable','Warp','technical',1760000000.0,1760000000.0);
CREATE TABLE transform_specs (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    instruction TEXT NOT NULL,
    is_expanding INTEGER NOT NULL DEFAULT 0,
    is_built_in INTEGER NOT NULL DEFAULT 0,
    updated_at REAL NOT NULL,
    deleted_at REAL
);
INSERT INTO transform_specs VALUES('prompt-engineer','Prompt Engineer','Turn this rough spoken idea into a clear, structured, high-signal AI prompt with Goal, Context, Constraints, and Output Format sections.',1,1,1.0,NULL);
INSERT INTO transform_specs VALUES('executive-tighten','Executive Tighten','Tighten this text by ~40% so it is crisp, direct, and executive-ready while keeping every fact, date, name, and number.',0,1,1.0,NULL);
INSERT INTO transform_specs VALUES('fix-grammar','Fix Grammar Only','Fix only grammar, spelling, and punctuation while keeping the original wording and voice intact.',0,1,1.0,NULL);
INSERT INTO transform_specs VALUES('action-bullets','Action Bullets','Convert this text into a concise bulleted list of clear action items.',0,1,1.0,NULL);
CREATE TABLE quick_notes (
    id TEXT PRIMARY KEY,
    title TEXT NOT NULL,
    body TEXT NOT NULL,
    pinned INTEGER NOT NULL DEFAULT 0,
    created_at REAL NOT NULL,
    updated_at REAL NOT NULL,
    deleted_at REAL
);
CREATE TABLE pending_deletes (
    id TEXT PRIMARY KEY,
    note_title TEXT,
    note_body TEXT
);
CREATE TABLE kv_settings (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
);
INSERT INTO kv_settings VALUES('v2_legacy_migrated','1');
CREATE INDEX idx_history_created ON history_items(created_at DESC);
CREATE INDEX idx_history_retryable ON history_items(created_at DESC)
    WHERE deleted_at IS NULL AND state = 'failed_retryable' AND audio_rel_path IS NOT NULL;
CREATE INDEX idx_notes_updated ON quick_notes(updated_at DESC);
CREATE INDEX idx_snippet_trigger_key ON snippet_items(trigger_key) WHERE deleted_at IS NULL;
COMMIT;
