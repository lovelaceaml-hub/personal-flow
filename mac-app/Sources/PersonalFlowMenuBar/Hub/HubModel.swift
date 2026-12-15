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
        case tones = "Tones & Transforms"
        case settings = "Settings & iPhone"

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .home: return "waveform.circle.fill"
            case .history: return "clock.arrow.circlepath"
            case .notes: return "note.text"
            case .library: return "character.book.closed.fill"
            case .tones: return "sparkles"
            case .settings: return "gearshape.fill"
            }
        }
    }

    var selectedSection: Section = .home
    var stats = DictationStats()
    var history: [HistoryItem] = []
    var notes: [QuickNote] = []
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

    let coordinator: DictationCoordinator
    var onBindingsChanged: ((HotkeyBindings) -> Void)?
    var onTogglePause: ((Bool) -> Void)?
    var onRecordQuickNote: (() -> Void)?

    init(coordinator: DictationCoordinator) {
        self.coordinator = coordinator
        super.init()
        reloadAll()
    }

    func reloadHistory() {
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
        launchAtLoginEnabled = LoginItem.isEnabled
        checkEnvironmentHelpers()
        loadIPhoneSigningStatus()
    }

    func checkEnvironmentHelpers() {
        wisprRunning = NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier?.lowercased().contains("wispr") == true
        }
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
            reloadAll()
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

    func addVocabulary(wrong: String, correct: String) {
        let w = wrong.trimmingCharacters(in: .whitespacesAndNewlines)
        let c = correct.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty, !c.isEmpty else { return }
        try? coordinator.database.upsertVocabulary(VocabEntry(wrong: w, correct: c))
        reloadAll()
        coordinator.triggerBackgroundSync()
    }

    func deleteVocabulary(_ entry: VocabEntry) {
        var copy = entry
        copy.deletedAt = Date()
        copy.updatedAt = Date()
        try? coordinator.database.upsertVocabulary(copy)
        reloadAll()
        coordinator.triggerBackgroundSync()
    }

    func importVocabularyCSV(_ csv: String) -> Int {
        var count = 0
        for line in csv.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.lowercased().hasPrefix("wrong,") { continue }
            let parts = trimmed.split(separator: ",", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            if parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty {
                try? coordinator.database.upsertVocabulary(VocabEntry(wrong: parts[0], correct: parts[1]))
                count += 1
            } else if parts.count == 1, !parts[0].isEmpty {
                try? coordinator.database.upsertVocabulary(VocabEntry(wrong: parts[0].lowercased(), correct: parts[0]))
                count += 1
            }
        }
        reloadAll()
        coordinator.triggerBackgroundSync()
        return count
    }

    func addSnippet(trigger: String, expansion: String) {
        let t = trigger.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !expansion.isEmpty else { return }
        try? coordinator.database.upsertSnippet(SnippetEntry(trigger: t, expansion: expansion))
        reloadAll()
        coordinator.triggerBackgroundSync()
    }

    func deleteSnippet(_ entry: SnippetEntry) {
        var copy = entry
        copy.deletedAt = Date()
        copy.updatedAt = Date()
        try? coordinator.database.upsertSnippet(copy)
        reloadAll()
        coordinator.triggerBackgroundSync()
    }

    func saveNote(_ note: QuickNote) {
        var copy = note
        copy.updatedAt = Date()
        try? coordinator.database.upsertNote(copy)
        reloadAll()
        coordinator.triggerBackgroundSync()
    }

    func deleteNote(_ note: QuickNote) {
        var copy = note
        copy.deletedAt = Date()
        copy.updatedAt = Date()
        try? coordinator.database.upsertNote(copy)
        reloadAll()
        coordinator.triggerBackgroundSync()
    }

    func saveAppMapping(bundleID: String, appName: String, toneID: String) {
        guard !bundleID.isEmpty else { return }
        try? coordinator.database.upsertAppToneMapping(AppToneMapping(bundleID: bundleID, appName: appName, toneID: toneID))
        reloadAll()
        coordinator.triggerBackgroundSync()
    }

    func saveTransform(_ spec: TransformSpec) {
        var copy = spec
        copy.updatedAt = Date()
        try? coordinator.database.upsertTransform(copy)
        reloadAll()
        coordinator.triggerBackgroundSync()
    }

    // MARK: - Audio Playback

    func toggleAudioPlayback(for item: HistoryItem) {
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
