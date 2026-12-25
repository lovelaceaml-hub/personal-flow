import AppKit
import AVFoundation
import PersonalFlowContracts
import PersonalFlowCore
import SwiftUI

@MainActor
@Observable
final class HubModel: NSObject, AVAudioPlayerDelegate, RecordActions {
    /// The same five places as the iPhone tabs.
    enum Section: String, CaseIterable, Identifiable {
        case home = "Home"
        case records = "Records"
        case library = "Library"
        case insights = "Insights"
        case settings = "Settings"

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .home: "waveform"
            case .records: "tray"
            case .library: "character.book.closed"
            case .insights: "chart.bar"
            case .settings: "gearshape"
            }
        }
    }

    enum LibraryPage: String, CaseIterable, Identifiable {
        case words = "Words"
        case snippets = "Snippets"
        case writing = "Writing"

        var id: Self { self }
    }

    enum SettingsPage: String, CaseIterable, Identifiable {
        case dictation = "Dictation"
        case providers = "Providers"
        case devices = "Devices"
        case privacy = "Privacy and startup"

        var id: Self { self }
    }

    var selectedSection: Section = .home
    var libraryPage: LibraryPage = .words
    /// Words typed on the Words page and not added yet. They wait while another page is open.
    var newWord = NewWord()

    struct NewWord {
        var correct = ""
        var heard = ""
        /// Pasted into Import.
        var pasted = ""
    }
    var settingsPage: SettingsPage = .dictation
    /// Notes, dictations and meetings, with the open item and everything not saved yet.
    let records: RecordsModel
    /// The sheet that records a meeting is up.
    var recordingMeeting = false
    var vocabulary: [VocabEntry] = []
    var snippets: [SnippetEntry] = []
    var tones: [ToneProfile] = []
    var appMappings: [AppToneMapping] = []

    var config = CloudConfig()
    var contextAwarenessEnabled = true
    var hotkeysPaused = false
    var bindings: HotkeyBindings = .default
    var launchAtLoginEnabled = false
    var soundCuesEnabled = true

    var wisprRunning = false
    var fnEmojiPopupActive = false
    var lastSyncAt: String = "Never"
    var isSyncing = false
    var syncError: String?
    /// Something that did not work. It stays until it is dismissed.
    var statusBanner: String?
    /// A confirmation. It clears itself.
    var toast: String?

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
    var meetingArchive: MeetingArchive { records.archive }
    var meetingCapture: MeetingCaptureService?

    let coordinator: DictationCoordinator
    let insights: InsightsModel
    let isPreview: Bool
    var onBindingsChanged: ((HotkeyBindings) -> Void)?
    var onChoosingTrigger: ((Bool) -> Void)?
    var isShortcutFree: ((KeyChord) -> Bool)?
    /// Hands the presses of the assigned triggers to Settings instead of acting on them. Nil ends it.
    var onTestingTriggers: ((((String) -> Void)?) -> Void)?
    /// Another app holds these shortcuts.
    var takenShortcuts: Set<ClickPurpose> = []
    var onTogglePause: ((Bool) -> Void)?
    var onRecordQuickNote: (() -> Void)?
    var onSoundCuesChanged: ((Bool) -> Void)?
    var canCheckMicrophone: (() -> Bool)?
    private(set) var checkingMicrophone = false

    func beginMicrophoneCheck() -> Bool {
        guard canCheckMicrophone?() == true, !checkingMicrophone, audioPlayer?.isPlaying != true else { return false }
        checkingMicrophone = true
        return true
    }

    func endMicrophoneCheck() { checkingMicrophone = false }

    init(coordinator: DictationCoordinator, archive: MeetingArchive, isPreview: Bool = false) {
        self.isPreview = isPreview
        self.coordinator = coordinator
        insights = InsightsModel(database: coordinator.database)
        records = RecordsModel(coordinator: coordinator, archive: archive)
        super.init()
        records.actions = self
        records.cleaner = { text, protected in MacCleanup.clean(text, protected: protected, endsText: true) }
        records.onChange = { [weak self, coordinator] in
            self?.reloadLibrary()
            coordinator.triggerBackgroundSync()
        }
        records.beforeMeetingDelete = { [weak self] id in try self?.prepareMeetingDelete(id) }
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
        records.saveEverything()
        isPresented = false
    }

    func reloadHistory() {
        guard isPresented else { return }
        records.reload()
    }

    // MARK: - Places

    /// Opens Records on one kind of item, from the top.
    func show(_ filter: RecordFilter) {
        records.show(filter)
        selectedSection = .records
    }

    func open(_ record: FlowRecord) {
        records.show(.all)
        records.open(record.id)
        selectedSection = .records
    }

    func showAttention() {
        records.showAttention()
        selectedSection = .records
    }

    func showSettings(_ page: SettingsPage) {
        settingsPage = page
        selectedSection = .settings
    }

    // MARK: - What needs attention

    var attention: [HubAttention] {
        var state = HubAttention.State()
        state.hotkeysPaused = hotkeysPaused
        state.globeOpensEmoji = fnEmojiPopupActive && bindings.dictate == .fnGlobe
        state.otherDictationAppRunning = wisprRunning
        state.canTranscribe = config.hasAnyTranscriptionKey
        state.waiting = records.attention
        state.syncError = syncError
        state.iPhoneAppExpires = iphoneProfileExpiresAt
        return HubAttention.items(state)
    }

    var statusLine: String {
        HubAttention.statusLine(paused: hotkeysPaused, needsAttention: !attention.isEmpty, syncs: config.hasSyncConfig,
                                isSyncing: isSyncing, syncFailed: syncError != nil, lastSync: lastSyncAt)
    }

    func act(_ fix: HubAttention.Fix) {
        switch fix {
        case .globeKey: disableMacOSFnEmojiPopup()
        case .resumeHotkeys, .pauseHotkeys:
            hotkeysPaused = fix == .pauseHotkeys
            onTogglePause?(hotkeysPaused)
        case .providers: showSettings(.providers)
        case .retry(let id):
            if let item = records.attention.first(where: { $0.id == id }) { Task { await records.retry(item) } }
        case .showRecordings: showAttention()
        case .sync: Task { await syncNow() }
        case .devices: showSettings(.devices)
        }
    }

    /// Asks to record a meeting, with a title from the calendar when there is one.
    func startMeeting(title: String = "") {
        proposedMeetingTitle = title
        recordingMeeting = true
    }

    /// A meeting still being recorded or recovered is not deleted. Its shared copy and retained audio go with it.
    private func prepareMeetingDelete(_ id: UUID) throws {
        guard let capture = meetingCapture else { return }
        guard capture.canDeleteMeeting(id: id) else { throw RecordsModel.meetingInUse }
        try MeetingShareStore(profileID: MeetingArchive.defaultProfileID).revoke(id)
        capture.refreshRecovery()
        if capture.recoverableRecords.contains(where: { $0.id == id }) { try capture.discardRecovery(id: id) }
    }

    func reloadAll() {
        reloadHistory()
        reloadLibrary()
        let db = coordinator.database
        appMappings = db.listAppToneMappings()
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

    func reloadLibrary() {
        vocabulary = coordinator.database.listVocabulary()
        snippets = coordinator.database.listSnippets()
        tones = coordinator.database.listTones()
    }

    /// The library without what waits for its delete.
    var shownWords: [VocabEntry] { vocabulary.filter { !records.isLeaving($0) } }
    var shownSnippets: [SnippetEntry] { snippets.filter { !records.isLeaving($0) } }
    var shownStyles: [ToneProfile] { tones.filter { !records.isLeaving($0) } }

    func saveStyle(_ draft: StyleDraft, overriding: Bool) -> RecordsModel.SnippetResult {
        defer { reloadLibrary() }
        return records.save(draft, overriding: overriding)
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
        toast = "Tapping Globe no longer opens Emoji & Symbols."
    }

    /// Applies one change to the keys as stored now, never to a copy that may have failed to load.
    @discardableResult
    func updateConfig(saved message: String? = nil, _ change: (inout CloudConfig) -> Void) -> Bool {
        do {
            config = try coordinator.vault.updateConfig(change)
            if let message { toast = message }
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

    /// Why this trigger cannot be used, or nil once it is saved.
    func setClickTrigger(_ trigger: ClickTrigger?, for purpose: ClickPurpose = .dictate) -> String? {
        if let trigger {
            if bindings.isUsed(trigger, besides: purpose) { return "\(trigger.displayName) already does something else here." }
            var used: Set<KeyChord> = []
            if let key = transformShortcut.keyCode {
                used.insert(KeyChord(keyCode: UInt16(key), modifiers: [.control, .option, .shift]))
            }
            if let refusal = TriggerRules.refusal(for: trigger, system: MappedShortcut.usedByMacOS(), app: used) { return refusal }
            if case .keys(let chord) = trigger, isShortcutFree?(chord) == false {
                return "Another app already uses \(chord.displayName)."
            }
        }
        var changed = bindings
        changed.setTrigger(trigger, for: purpose)
        saveBindings(changed)
        return nil
    }

    func setContextAwareness(_ enabled: Bool) {
        contextAwarenessEnabled = enabled
        try? coordinator.database.setSettings(["context_awareness_enabled": enabled ? "1" : "0"])
    }

    func setSoundCues(_ enabled: Bool) {
        soundCuesEnabled = enabled
        try? coordinator.database.setSettings(["sound_cues_enabled": enabled ? "1" : "0"])
        onSoundCuesChanged?(enabled)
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
            toast = "Synced."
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
            let gistID = try await coordinator.sync.createSecretGist(
                token: config.githubToken,
                initialSnapshot: coordinator.sync.exportLocalSnapshot(from: coordinator.database),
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
        records.finishWordDelete()
        return persist { db in
            try db.saveLibraryWord(correct, replacing: wrong)
            vocabulary = db.listVocabulary()
        }
    }

    /// Lines of `misheard,correct` or one term each. Quoted fields may contain commas.
    func importVocabularyCSV(_ csv: String) throws -> Int {
        let entries = try VocabEntry.parseCSV(csv)
        guard !entries.isEmpty else { return 0 }
        records.finishWordDelete()
        try coordinator.database.importVocabulary(entries)
        vocabulary = coordinator.database.listVocabulary()
        coordinator.triggerBackgroundSync()
        return entries.count
    }

    func saveSnippet(_ draft: SnippetDraft, overriding: Bool) -> RecordsModel.SnippetResult {
        defer { reloadLibrary() } // Also after a clash, so the page can show the newer one.
        return records.save(draft, overriding: overriding)
    }

    func saveAppMapping(bundleID: String, appName: String, toneID: String) {
        guard !bundleID.isEmpty else { return }
        persist { db in
            try db.setAppStyle(toneID, forBundleID: bundleID, named: appName)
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

    /// A writing choice that takes effect at once.
    func changeWriting(_ change: (FlowDatabase) throws -> Void) { persist(change) }

    // MARK: - What Records asks of this Mac

    /// Plays or stops a saved recording. Returns the reason when it cannot play.
    func togglePlayback(for item: HistoryItem) -> String? {
        if playingHistoryID == item.id {
            audioPlayer?.stop()
            playingHistoryID = nil
            return nil
        }
        guard !checkingMicrophone else { return "Finish the microphone check first." }
        audioPlayer?.stop()
        playingHistoryID = nil
        guard let name = item.audioRelPath,
              case let url = coordinator.database.recordingsDirectory.appendingPathComponent(name),
              FileManager.default.fileExists(atPath: url.path) else {
            return "This recording is no longer on this Mac. Audio is kept for 14 days."
        }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            guard player.play() else { throw CocoaError(.fileReadCorruptFile) }
            audioPlayer = player
            playingHistoryID = item.id
            return nil
        } catch {
            return "This recording couldn’t be played."
        }
    }

    func retryRecording(id: String) async -> RetryResult {
        do {
            return .done(notice: coordinator.notice(for: try await coordinator.retryFailedItem(id: id)))
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    func copyText(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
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

        let (renewed, output) = await Self.install("resign-iphone.sh", ["--force"], phone: "owner")
        resignResult = renewed
            ? "Your iPhone app was renewed." : "The iPhone app was not renewed. Open Details for the reason."
        resignOutput = output
        loadIPhoneSigningStatus()
    }

    /// Runs one of the scripts that put the app on a family iPhone. Only one installation runs at a time.
    func runInstaller(_ name: String, _ arguments: [String], phone: String? = nil) async -> (done: Bool, output: String) {
        guard !isResigning else { return (false, "Another installation is running.") }
        isResigning = true
        defer { isResigning = false }
        return await Self.install(name, arguments, phone: phone)
    }

    /// `phone` is the only one to do. The output is the last lines, which end with the reason.
    private static func install(_ name: String, _ arguments: [String], phone: String?) async -> (Bool, String) {
        let script = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Projects/personal-flow/scripts/\(name)").path
        guard FileManager.default.isExecutableFile(atPath: script) else { return (false, "The script is missing on this Mac: \(script)") }
        return await Task.detached(priority: .userInitiated) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/bash")
            proc.arguments = [script] + arguments
            if let phone { proc.environment = ProcessInfo.processInfo.environment.merging(["PF_PHONE": phone]) { $1 } }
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
    }
}
