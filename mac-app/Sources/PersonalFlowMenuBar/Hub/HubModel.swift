import AppKit
import AVFoundation
import PersonalFlowContracts
import PersonalFlowCore
import SwiftUI

@MainActor
@Observable
final class HubModel: NSObject, AVAudioPlayerDelegate {
    enum Section: String, CaseIterable, Identifiable {
        case home = "Home"
        case history = "History"
        case notes = "Quick Notes"
        case library = "Dictionary & Snippets"
        case tones = "Writing & Transforms"
        case meetings = "Meetings"
        case insights = "Insights"
        case settings = "Settings"

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .home: return "waveform.circle.fill"
            case .history: return "clock.arrow.circlepath"
            case .notes: return "note.text"
            case .library: return "character.book.closed.fill"
            case .tones: return "sparkles"
            case .meetings: return "person.2.wave.2"
            case .insights: return "chart.bar.xaxis"
            case .settings: return "gearshape"
            }
        }
    }

    var selectedSection: Section = .home
    var stats = DictationStats()
    var history: [HistoryItem] = []
    var notes: [QuickNote] = []
    struct NoteDraft {
        let original: QuickNote
        var edited: QuickNote
    }
    // Unsaved edits survive switching Hub sections and filtering the note list.
    var noteDrafts: [String: NoteDraft] = [:]
    /// A note whose saved version changed underneath the one being edited.
    var conflictedNoteID: String?
    private var draftSaves: [String: Task<Void, Never>] = [:]
    var vocabulary: [VocabEntry] = []
    var snippets: [SnippetEntry] = []
    var tones: [ToneProfile] = []
    var appMappings: [AppToneMapping] = []
    var transforms: [TransformSpec] = []

    var config = CloudConfig()
    var contextAwarenessEnabled = true
    var hotkeysPaused = false
    var bindings: HotkeyBindings = .default
    var launchAtLoginEnabled = false
    var soundCuesEnabled = true
    private(set) var retryingIDs: Set<String> = []

    var wisprRunning = false
    var fnEmojiPopupActive = false
    var lastSyncAt: String = "Never"
    var isSyncing = false
    var syncError: String?
    var statusBanner: String?

    var playingHistoryID: String?
    private var audioPlayer: AVAudioPlayer?

    var iphoneProfileExpiresAt: Date?
    /// What the last renewal did, in a sentence. The script's own words are in `resignOutput`.
    var resignResult: String?
    var resignOutput: String = ""
    var isResigning = false

    var transformShortcut: TransformShortcutPreference = .disabled
    var transformShortcutStatus = "Disabled"
    var onTransformShortcutChange: ((TransformShortcutPreference) -> Void)?
    var proposedMeetingTitle = ""
    var meetingArchive: MeetingArchive?
    var meetingCapture: MeetingCaptureService?

    let coordinator: DictationCoordinator
    let insights: InsightsModel
    let isPreview: Bool
    var onBindingsChanged: ((HotkeyBindings) -> Void)?
    var onTogglePause: ((Bool) -> Void)?
    var onRecordQuickNote: (() -> Void)?
    var canCheckMicrophone: (() -> Bool)?
    private(set) var checkingMicrophone = false

    func beginMicrophoneCheck() -> Bool {
        guard canCheckMicrophone?() == true, !checkingMicrophone, audioPlayer?.isPlaying != true else { return false }
        checkingMicrophone = true
        return true
    }

    func endMicrophoneCheck() { checkingMicrophone = false }

    init(coordinator: DictationCoordinator, isPreview: Bool = false) {
        self.isPreview = isPreview
        self.coordinator = coordinator
        insights = InsightsModel(database: coordinator.database)
        super.init()
        // The menu bar starts without a window. Defer fetching the Hub collections until show().
        config = coordinator.vault.loadConfig()
        NotificationCenter.default.addObserver(
            self, selector: #selector(syncDidFinish), name: DictationCoordinator.syncDidFinish, object: nil
        )
    }

    @objc private func syncDidFinish() {
        syncError = coordinator.lastSyncError
        guard isPresented else { return }
        reloadAll()
    }

    private(set) var isPresented = false

    func willShow() {
        isPresented = true
        reloadAll()
        coordinator.syncIfStale()
    }

    func didClose() {
        saveNoteDrafts()
        isPresented = false
    }

    func reloadHistory() {
        guard isPresented else { return }
        let db = coordinator.database
        stats = db.computeStats()
        history = db.listHistory(limit: 250)
        notes = db.listNotes()
    }

    func reloadAll() {
        reloadHistory()
        let db = coordinator.database
        vocabulary = db.listVocabulary()
        snippets = db.listSnippets()
        tones = db.listTones()
        appMappings = db.listAppToneMappings()
        transforms = db.listTransforms()
        config = coordinator.vault.loadConfig()
        contextAwarenessEnabled = db.getSettingBool("context_awareness_enabled", default: true)
        soundCuesEnabled = db.getSettingBool("sound_cues_enabled", default: true)
        lastSyncAt = db.getSetting("last_sync_at") ?? "Never"
        if let rawBindings = db.getSetting("hotkey_bindings"),
           let data = rawBindings.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(HotkeyBindings.self, from: data) {
            bindings = decoded
        }
        guard !isPreview else { return }
        launchAtLoginEnabled = LoginItem.isEnabled
        checkEnvironmentHelpers()
        loadIPhoneSigningStatus()
    }

    func checkEnvironmentHelpers() {
        // Query Launch Services directly. Reading every application's bundle
        // identifier synchronously can stall the Hub before its first frame.
        wisprRunning = !NSRunningApplication.runningApplications(
            withBundleIdentifier: "com.electron.wispr-flow"
        ).isEmpty
        if let val = UserDefaults(suiteName: "com.apple.HIToolbox")?.object(forKey: "AppleFnUsageType") as? Int {
            fnEmojiPopupActive = (val != 0)
        } else {
            fnEmojiPopupActive = false
        }
    }

    func disableMacOSFnEmojiPopup() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        p.arguments = ["write", "com.apple.HIToolbox", "AppleFnUsageType", "-int", "0"]
        try? p.run()
        p.waitUntilExit()
        fnEmojiPopupActive = false
        statusBanner = "Tapping Globe no longer opens Emoji & Symbols."
    }

    /// Applies one change to the keys as stored now, never to a copy that may have failed to load.
    @discardableResult
    func updateConfig(saved message: String? = nil, _ change: (inout CloudConfig) -> Void) -> Bool {
        do {
            config = try coordinator.vault.updateConfig(change)
            if let message { statusBanner = message }
            return true
        } catch {
            statusBanner = "Your keys could not be saved. Nothing was changed."
            return false
        }
    }

    func saveBindings(_ newBindings: HotkeyBindings) {
        bindings = newBindings
        if let data = try? JSONEncoder().encode(newBindings),
           let json = String(data: data, encoding: .utf8) {
            try? coordinator.database.setSettings(["hotkey_bindings": json])
        }
        onBindingsChanged?(newBindings)
    }

    func setContextAwareness(_ enabled: Bool) {
        contextAwarenessEnabled = enabled
        try? coordinator.database.setSettings(["context_awareness_enabled": enabled ? "1" : "0"])
    }

    func setSoundCues(_ enabled: Bool) {
        soundCuesEnabled = enabled
        try? coordinator.database.setSettings(["sound_cues_enabled": enabled ? "1" : "0"])
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        if let problem = LoginItem.setEnabled(enabled) { statusBanner = problem }
        launchAtLoginEnabled = LoginItem.isEnabled
    }

    func syncNow() async {
        guard !isSyncing else { return }
        isSyncing = true
        syncError = nil
        defer { isSyncing = false }
        do {
            _ = try await coordinator.sync.syncNow(database: coordinator.database, config: config)
            if isPresented {
                reloadAll()
            } else {
                lastSyncAt = coordinator.database.getSetting("last_sync_at") ?? "Never"
            }
            statusBanner = "Synced."
        } catch {
            syncError = error.localizedDescription
        }
    }

    func createSecretGistIfNeeded() async {
        guard !config.githubToken.isEmpty else {
            syncError = "Add a GitHub token first."
            return
        }
        isSyncing = true
        syncError = nil
        defer { isSyncing = false }
        do {
            let key = config.gistAESKeyBase64.isEmpty ? EncryptedGistSync.generateAESKeyBase64() : config.gistAESKeyBase64
            let snap = SyncSnapshot(
                vocabulary: vocabulary,
                snippets: snippets,
                tones: tones,
                appToneMappings: appMappings,
                transforms: transforms,
                notes: notes,
                recentHistory: Array(history.prefix(200))
            )
            let gistID = try await coordinator.sync.createSecretGist(
                token: config.githubToken,
                initialSnapshot: snap,
                keyBase64: key
            )
            updateConfig(saved: "Private gist created. Sync is on.") {
                $0.gistAESKeyBase64 = key
                $0.gistID = gistID
            }
        } catch {
            syncError = error.localizedDescription
        }
    }

    func generateQRCodeImage() -> NSImage? {
        (try? QRProvisioningPayload(from: config).encodeToString()).flatMap(NSImage.qrCode)
    }

    // MARK: - Library & Notes CRUD

    // Only refresh the edited collection. A write failure keeps the user's draft intact.
    @discardableResult
    private func persist(_ change: (FlowDatabase) throws -> Void) -> Bool {
        do {
            try change(coordinator.database)
            coordinator.triggerBackgroundSync()
            return true
        } catch {
            statusBanner = "Changes could not be saved. Check available storage and try again."
            return false
        }
    }

    @discardableResult
    func addVocabulary(wrong: String, correct: String) -> Bool {
        guard !correct.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return persist { db in
            try db.saveLibraryWord(correct, replacing: wrong)
            vocabulary = db.listVocabulary()
        }
    }

    func deleteVocabulary(_ entry: VocabEntry) {
        _ = persist { db in
            try db.removeLibraryEntry(entry)
            vocabulary = db.listVocabulary()
        }
    }

    /// Lines of `misheard,correct` or one term each. Quoted fields may contain commas.
    func importVocabularyCSV(_ csv: String) throws -> Int {
        let entries = try VocabEntry.parseCSV(csv)
        guard !entries.isEmpty else { return 0 }
        try coordinator.database.importVocabulary(entries)
        vocabulary = coordinator.database.listVocabulary()
        coordinator.triggerBackgroundSync()
        return entries.count
    }

    @discardableResult
    func saveSnippet(_ entry: SnippetEntry) -> Bool {
        persist { db in
            try db.upsertSnippet(entry)
            snippets = db.listSnippets()
        }
    }

    func deleteSnippet(_ entry: SnippetEntry) {
        var copy = entry
        copy.deletedAt = Date()
        copy.updatedAt = Date()
        saveSnippet(copy)
    }

    @discardableResult
    func createNote(_ note: QuickNote) -> Bool {
        persist { db in
            try db.upsertNote(note)
            notes = db.listNotes()
        }
    }

    enum NoteResult: Equatable { case saved, conflict, failed }

    @discardableResult
    func commitNote(_ draft: NoteDraft, delete: Bool = false) -> NoteResult {
        let db = coordinator.database
        var copy = delete ? draft.original : draft.edited
        copy.updatedAt = Date()
        if delete { copy.deletedAt = copy.updatedAt }
        do {
            let saved = try db.replaceNote(copy, ifUnchanged: draft.original)
            notes = db.listNotes()
            guard saved else {
                conflictedNoteID = copy.id
                return .conflict
            }
            noteDrafts[copy.id] = nil
            coordinator.triggerBackgroundSync()
            return .saved
        } catch {
            statusBanner = "Changes could not be saved. Check available storage and try again."
            return .failed
        }
    }

    /// Edits save themselves shortly after he stops typing.
    func editNote(_ draft: NoteDraft) {
        let id = draft.original.id
        noteDrafts[id] = draft.edited == draft.original ? nil : draft
        draftSaves[id]?.cancel()
        draftSaves[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled, let self else { return }
            self.draftSaves[id] = nil
            guard self.conflictedNoteID != id, let draft = self.noteDrafts[id] else { return }
            self.commitNote(draft)
        }
    }

    /// Before the window closes or the app quits. An edit that conflicts with a newer version from
    /// another device is kept as a separate note.
    func saveNoteDrafts() {
        draftSaves.values.forEach { $0.cancel() }
        draftSaves = [:]
        for draft in Array(noteDrafts.values) where commitNote(draft) == .conflict {
            let copy = QuickNote(title: draft.edited.title, body: draft.edited.body, pinned: draft.edited.pinned)
            if createNote(copy) { noteDrafts[draft.original.id] = nil }
        }
        conflictedNoteID = nil
    }

    @discardableResult
    func toggleNotePin(_ note: QuickNote) -> NoteResult {
        let db = coordinator.database
        guard let current = db.listNotes().first(where: { $0.id == note.id }) else { return .conflict }
        guard current == note, noteDrafts[note.id].map({ $0.original == current }) ?? true else {
            notes = db.listNotes()
            return .conflict
        }
        var pinnedVersion = current
        pinnedVersion.pinned.toggle()
        pinnedVersion.updatedAt = Date()
        do {
            guard try db.replaceNote(pinnedVersion, ifUnchanged: current) else {
                notes = db.listNotes()
                return .conflict
            }
            notes = db.listNotes()
            if let draft = noteDrafts[note.id], let persisted = notes.first(where: { $0.id == note.id }) {
                var edited = draft.edited
                edited.pinned = persisted.pinned
                edited.updatedAt = persisted.updatedAt
                let rebased = NoteDraft(original: persisted, edited: edited)
                noteDrafts[note.id] = rebased.edited == rebased.original ? nil : rebased
            }
            coordinator.triggerBackgroundSync()
            return .saved
        } catch {
            statusBanner = "Changes could not be saved. Check available storage and try again."
            return .failed
        }
    }

    func saveAppMapping(bundleID: String, appName: String, toneID: String) {
        guard !bundleID.isEmpty else { return }
        persist { db in
            try db.upsertAppToneMapping(AppToneMapping(bundleID: bundleID, appName: appName, toneID: toneID))
            appMappings = db.listAppToneMappings()
        }
    }

    func deleteAppMapping(_ mapping: AppToneMapping) {
        var copy = mapping
        copy.deletedAt = Date()
        copy.updatedAt = Date()
        persist { db in
            try db.upsertAppToneMapping(copy)
            appMappings = db.listAppToneMappings()
        }
    }

    func deleteTransform(_ spec: TransformSpec) {
        var copy = spec
        copy.deletedAt = Date()
        saveTransform(copy)
    }

    // MARK: - History

    func retry(_ item: HistoryItem) {
        guard retryingIDs.insert(item.id).inserted else { return }
        Task {
            defer { retryingIDs.remove(item.id) }
            do {
                _ = try await coordinator.retryFailedItem(id: item.id)
                statusBanner = "Transcribed. The text is in History."
            } catch { statusBanner = error.localizedDescription }
            reloadHistory()
        }
    }

    func deleteHistory(_ item: HistoryItem) {
        do {
            try coordinator.database.softDeleteHistory(id: item.id)
            reloadHistory()
            coordinator.triggerBackgroundSync()
        } catch {
            statusBanner = "Couldn’t delete the recording."
        }
    }

    @discardableResult
    func saveTransform(_ spec: TransformSpec) -> Bool {
        var copy = spec
        copy.updatedAt = Date()
        return persist { db in
            try db.upsertTransform(copy)
            transforms = db.listTransforms()
        }
    }

    // MARK: - Audio Playback

    func toggleAudioPlayback(for item: HistoryItem) {
        guard !checkingMicrophone else { return }
        if playingHistoryID == item.id {
            audioPlayer?.stop()
            playingHistoryID = nil
            return
        }
        guard let rel = item.audioRelPath else { return }
        let url = coordinator.database.recordingsDirectory.appendingPathComponent(rel)
        guard FileManager.default.fileExists(atPath: url.path) else {
            statusBanner = "The audio is no longer on this Mac. Recordings are kept for 14 days."
            return
        }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            player.play()
            audioPlayer = player
            playingHistoryID = item.id
        } catch {
            statusBanner = "This recording couldn’t be played."
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.playingHistoryID = nil
        }
    }

    // MARK: - iPhone Signing Status

    func loadIPhoneSigningStatus() {
        let statusURL = coordinator.database.rootDirectory.appendingPathComponent("iphone-signing-status.json")
        guard let data = try? Data(contentsOf: statusURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let iso = obj["expires_at"] as? String else {
            return
        }
        iphoneProfileExpiresAt = ISO8601DateFormatter().date(from: iso)
    }

    func triggerIPhoneResign() async {
        guard !isResigning else { return }
        isResigning = true
        resignResult = "Looking for your iPhone…"
        resignOutput = ""
        defer { isResigning = false }

        let script = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Projects/personal-flow/scripts/resign-iphone.sh").path
        guard FileManager.default.isExecutableFile(atPath: script) else {
            resignResult = "The renewal script is missing on this Mac."
            resignOutput = script
            return
        }

        let (renewed, output): (Bool, String) = await Task.detached(priority: .userInitiated) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/bash")
            proc.arguments = [script, "--force"]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = pipe
            do {
                try proc.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                let lastLines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).suffix(5)
                return (proc.terminationStatus == 0, lastLines.joined(separator: "\n"))
            } catch {
                return (false, error.localizedDescription)
            }
        }.value

        resignResult = renewed
            ? "Your iPhone app was renewed." : "The iPhone app was not renewed. Open Details for the reason."
        resignOutput = output
        loadIPhoneSigningStatus()
    }
}
