/// A made-up library written by version 3.1 build 30 itself, the last one for family phones before every phone got the same
/// app. Kept as text, never as a database file.
enum FamilyLibrary31 {
    static let config = #"{"anthropicCommandModel":"claude-sonnet-5-5","anthropicKey":"family","anthropicPolishModel":"claude-haiku-5-5","deepgramKey":"family","family":{"authorization":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc","fingerprint":"webpki","host":"pf-voice-0123456789ab.example.workers.dev"},"gistAESKeyBase64":"","gistID":"","githubToken":"","groqKey":"family","groqTurboEnabled":true,"offlineReady":true,"openAIASRModel":"gpt-4o-transcribe","openAIFallbackCommandModel":"gpt-6.1-terra","openAIFallbackPolishModel":"gpt-6-luna","openAIKey":"family","realtimeStreamingEnabled":false}"#

    static let meeting = #"{"id":"00000000-0000-4000-8000-000000000001","segments":[{"id":"00000000-0000-4000-8000-000000000002","start":0,"speaker":"A","text":"We decided to plant tulips.","end":4}],"insights":[],"title":"Garden plan","startedAt":819492800}"#

    static let sql = #"""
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
INSERT INTO history_items VALUES('family-dictation-0','iphone_keyboard','delivered','sample number 0','Sample number 0.','Sample number 0.',NULL,NULL,NULL,NULL,'casual','nova-3',NULL,NULL,0,NULL,NULL,1200,0,0,3,0,1797800000.0,1797800000.0,NULL);
INSERT INTO history_items VALUES('family-dictation-1','iphone_note','saved_to_notes','sample number 1','Sample number 1.','Sample number 1.',NULL,NULL,NULL,NULL,NULL,'nova-3',NULL,NULL,0,NULL,NULL,1200,0,0,3,1,1797713600.0,1797713600.0,NULL);
INSERT INTO history_items VALUES('family-dictation-2','iphone_keyboard','delivered','sample number 2','Sample number 2.','Sample number 2.',NULL,NULL,NULL,NULL,NULL,'nova-3',NULL,NULL,0,NULL,NULL,1200,0,0,3,0,1797627200.0,1797627200.0,NULL);
INSERT INTO history_items VALUES('family-dictation-3','iphone_note','saved_to_notes','sample number 3','Sample number 3.','Sample number 3.',NULL,NULL,NULL,NULL,NULL,'nova-3',NULL,NULL,0,NULL,NULL,1200,0,0,3,0,1797540800.0,1797540800.0,NULL);
INSERT INTO history_items VALUES('family-dictation-4','iphone_keyboard','failed_retryable','sample number 4','Sample number 4.','Sample number 4.',NULL,'family-dictation-4.wav',NULL,NULL,NULL,'nova-3',NULL,NULL,0,NULL,NULL,1200,0,0,3,0,1797454400.0,1797454400.0,NULL);
INSERT INTO history_items VALUES('family-dictation-5','iphone_note','saved_to_notes','sample number 5','Sample number 5.','Sample number 5.',NULL,NULL,NULL,NULL,NULL,'apple-offline',NULL,NULL,0,NULL,NULL,1200,0,0,3,0,1797368000.0,1797368000.0,NULL);
CREATE TABLE vocabulary_items (
    id TEXT PRIMARY KEY,
    wrong TEXT NOT NULL,
    correct TEXT NOT NULL,
    phonetic_hint TEXT NOT NULL DEFAULT '',
    starred INTEGER NOT NULL DEFAULT 0,
    updated_at REAL NOT NULL,
    deleted_at REAL
);
INSERT INTO vocabulary_items VALUES('family-word-1','mira bell','Mirabel','',1,1797800000.0,NULL);
INSERT INTO vocabulary_items VALUES('library-Xy/ippo8RX7bGv3e5m7nRFz99kY/r/Qg1TmRTwWJjhA=','','Zephyrine','',0,1798235753.082875,NULL);
CREATE TABLE snippet_items (
    id TEXT PRIMARY KEY,
    trigger_phrase TEXT NOT NULL,
    expansion TEXT NOT NULL,
    starred INTEGER NOT NULL DEFAULT 0,
    updated_at REAL NOT NULL,
    deleted_at REAL
, sensitive INTEGER NOT NULL DEFAULT 0, quick_text INTEGER NOT NULL DEFAULT 0, templates_enabled INTEGER NOT NULL DEFAULT 0, trigger_key TEXT);
INSERT INTO snippet_items VALUES('family-snippet-1','Café hours','Open 9 to 5.',0,1797800000.0,NULL,0,1,0,'cafe hours');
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
INSERT INTO tone_profiles VALUES('casual','Casual','Relaxed, with short sentences.',1,1797800000.0,NULL);
INSERT INTO tone_profiles VALUES('family-tone-1','Garden club','Write cheerfully.',0,1797800000.0,NULL);
CREATE TABLE app_tone_mappings (
    bundle_id TEXT PRIMARY KEY,
    app_name TEXT NOT NULL,
    tone_id TEXT NOT NULL,
    updated_at REAL NOT NULL,
    deleted_at REAL
);
INSERT INTO app_tone_mappings VALUES('com.apple.MobileSMS','Messages','casual',1.0,NULL);
INSERT INTO app_tone_mappings VALUES('com.tinyspeck.slackmacgap','Slack','casual',1.0,NULL);
INSERT INTO app_tone_mappings VALUES('net.whatsapp.WhatsApp','WhatsApp','casual',1.0,NULL);
INSERT INTO app_tone_mappings VALUES('com.hnc.Discord','Discord','casual',1.0,NULL);
INSERT INTO app_tone_mappings VALUES('com.apple.mail','Mail','email',1.0,NULL);
INSERT INTO app_tone_mappings VALUES('com.microsoft.Outlook','Outlook','email',1.0,NULL);
INSERT INTO app_tone_mappings VALUES('com.microsoft.teams2','Microsoft Teams','work',1.0,NULL);
INSERT INTO app_tone_mappings VALUES('com.todesktop.230313mzl4w4u92','Cursor','technical',1.0,NULL);
INSERT INTO app_tone_mappings VALUES('com.apple.dt.Xcode','Xcode','technical',1.0,NULL);
INSERT INTO app_tone_mappings VALUES('com.microsoft.VSCode','VS Code','technical',1.0,NULL);
INSERT INTO app_tone_mappings VALUES('com.apple.Terminal','Terminal','technical',1.0,NULL);
INSERT INTO app_tone_mappings VALUES('com.googlecode.iterm2','iTerm2','technical',1.0,NULL);
INSERT INTO app_tone_mappings VALUES('dev.warp.Warp-Stable','Warp','technical',1.0,NULL);
INSERT INTO app_tone_mappings VALUES('com.example.garden','Garden','family-tone-1',1797800000.0,NULL);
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
INSERT INTO transform_specs VALUES('family-transform-1','Thank you note','Turn this into a thank you note.',0,0,1797800000.0,NULL);
CREATE TABLE quick_notes (
    id TEXT PRIMARY KEY,
    title TEXT NOT NULL,
    body TEXT NOT NULL,
    pinned INTEGER NOT NULL DEFAULT 0,
    created_at REAL NOT NULL,
    updated_at REAL NOT NULL,
    deleted_at REAL
);
INSERT INTO quick_notes VALUES('family-note-1','Shopping','Apples and rice',1,1797800000.0,1797800000.0,NULL);
CREATE TABLE kv_settings (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
);
INSERT INTO kv_settings VALUES('v2_legacy_migrated','1');
INSERT INTO kv_settings VALUES('writing.profile.global','{"structurePrompts":true,"smartFormatting":false,"strength":"concise"}');
INSERT INTO kv_settings VALUES('ios_active_tone_id','family-tone-1');
CREATE INDEX idx_history_created ON history_items(created_at DESC);
CREATE INDEX idx_history_retryable ON history_items(created_at DESC)
    WHERE deleted_at IS NULL AND state = 'failed_retryable' AND audio_rel_path IS NOT NULL;
CREATE INDEX idx_notes_updated ON quick_notes(updated_at DESC);
CREATE INDEX idx_snippet_trigger_key ON snippet_items(trigger_key) WHERE deleted_at IS NULL;
COMMIT;
"""#
}
