import AppKit
import AVFoundation
import CoreImage.CIFilterBuiltins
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

    var wisprRunning = false
    var fnEmojiPopupActive = false
    var lastSyncAt: String = "Never"
    var isSyncing = false
    var syncError: String?
    var statusBanner: String?

    var playingHistoryID: String?
    private var audioPlayer: AVAudioPlayer?

    var iphoneProfileExpiresAt: Date?
    var resignOutput: String = ""
    var isResigning = false

    var transformShortcut: TransformShortcutPreference = .disabled
    var transformShortcutStatus = "Disabled"
    var onTransformShortcutChange: ((TransformShortcutPreference) -> Void)?
    var proposedMeetingTitle = ""
    var meetingArchive: MeetingArchive?
    var meetingCapture: MeetingCaptureService?

    let coordinator: DictationCoordinator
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
        super.init()
        // The menu bar starts without a window. Defer fetching the Hub collections until show().
        config = coordinator.vault.loadConfig()
    }

    private(set) var isPresented = false

    func willShow() {
        isPresented = true
        reloadAll()
    }

    func didClose() {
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
        statusBanner = "Globe key set to Do Nothing so Fn dictation won't open Emoji."
    }

    func saveConfig(_ newConfig: CloudConfig) {
        do {
            try coordinator.vault.saveConfig(newConfig)
            config = newConfig
            statusBanner = "Keys saved securely to Keychain."
        } catch {
            statusBanner = "Keychain save failed: \(error.localizedDescription)"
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
            statusBanner = "Encrypted Gist sync complete."
        } catch {
            syncError = error.localizedDescription
        }
    }

    func createSecretGistIfNeeded() async {
        guard !config.githubToken.isEmpty else {
            syncError = "GitHub token is required to create a Secret Gist."
            return
        }
        isSyncing = true
        syncError = nil
        defer { isSyncing = false }
        do {
            var next = config
            if next.gistAESKeyBase64.isEmpty {
                next.gistAESKeyBase64 = EncryptedGistSync.generateAESKeyBase64()
            }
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
                token: next.githubToken,
                initialSnapshot: snap,
                keyBase64: next.gistAESKeyBase64
            )
            next.gistID = gistID
            saveConfig(next)
            statusBanner = "Secret Gist created & encrypted."
        } catch {
            syncError = error.localizedDescription
        }
    }

    func generateQRCodeImage() -> NSImage? {
        guard let payload = try? QRProvisioningPayload(from: config).encodeToString(),
              let data = payload.data(using: .utf8) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let rep = NSCIImageRep(ciImage: scaled)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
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

    func importVocabularyCSV(_ csv: String) -> Int? {
        let entries = csv.components(separatedBy: .newlines).compactMap { line -> VocabEntry? in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.lowercased().hasPrefix("wrong,") else { return nil }
            let parts = trimmed.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            guard let correct = parts.last, !correct.isEmpty else { return nil }
            let wrong = parts.count == 2 ? parts[0] : ""
            return VocabEntry(wrong: wrong, correct: correct)
        }
        guard !entries.isEmpty else { return 0 }
        guard persist({ db in
            try db.importVocabulary(entries)
            vocabulary = db.listVocabulary()
        }) else { return nil }
        return entries.count
    }

    @discardableResult
    func addSnippet(trigger: String, expansion: String) -> Bool {
        let t = trigger.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !expansion.isEmpty else { return false }
        return saveSnippet(SnippetEntry(trigger: t, expansion: expansion))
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
            guard saved else { return .conflict }
            noteDrafts[copy.id] = nil
            coordinator.triggerBackgroundSync()
            return .saved
        } catch {
            statusBanner = "Changes could not be saved. Check available storage and try again."
            return .failed
        }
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
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            player.play()
            audioPlayer = player
            playingHistoryID = item.id
        } catch {
            statusBanner = "Audio playback failed: \(error.localizedDescription)"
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
        resignOutput = "Checking connected iPhone via Xcode / devicectl…"
        defer { isResigning = false }

        let script = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Projects/personal-flow/scripts/resign-iphone.sh").path
        guard FileManager.default.isExecutableFile(atPath: script) else {
            resignOutput = "Re-sign script not found at \(script)."
            return
        }

        let output: String = await Task.detached(priority: .userInitiated) {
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
                return (["Refresh exited with status \(proc.terminationStatus)."] + lastLines.map(String.init))
                    .joined(separator: "\n")
            } catch {
                return "Failed to launch resign script: \(error.localizedDescription)"
            }
        }.value

        resignOutput = output
        loadIPhoneSigningStatus()
    }
}
