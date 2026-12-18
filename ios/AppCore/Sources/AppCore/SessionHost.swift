#if os(iOS)
import ActivityKit
import KeyboardCore
import AVFoundation
import Foundation
import Network
import Observation
import PersonalFlowContracts
import UIKit

@MainActor
@Observable
public final class SessionHost: NSObject, AVAudioPlayerDelegate {

    // MARK: - Observable State

    private(set) var appGroup: AppGroup.Probe
    private(set) var microphone: AVAudioApplication.recordPermission
    private(set) var isSessionWarm = false
    private(set) var sessionExpiresAt: Date?
    private let activeToneID = "auto"
    private(set) var activity: ActivityState = .idle
    private(set) var recordedSeconds: Double = 0
    private(set) var lastError: String?
    private(set) var statusMessage: String?

    private(set) var stats = DictationStats()
    private(set) var history: [HistoryItem] = []
    private(set) var notes: [QuickNote] = []
    private(set) var vocabulary: [VocabEntry] = []
    private(set) var snippets: [SnippetEntry] = []
    private(set) var tones: [ToneProfile] = []
    private(set) var transforms: [TransformSpec] = []
    private(set) var config = CloudConfig()
    private(set) var lastSyncAt: String = "Never"
    private(set) var isSyncing = false
    private(set) var profileExpiresAt: Date?
    private(set) var playingHistoryID: String?
    /// The app's visible tab. `personalflow://settings` (the keyboard's gear key) sets it.
    var selectedTab: AppTab = .home
    var idleTimeoutMinutes: Int = 60 {
        didSet { try? database.setSettings(["ios_idle_timeout_minutes": "\(idleTimeoutMinutes)"]) }
    }

    enum ActivityState: Equatable, Sendable {
        case idle
        case recording(isQuickNote: Bool)
        case processing
    }

    // MARK: - Collaborators

    let vault = KeychainVault()
    let database: FlowDatabase
    let coordinator: DictationCoordinator
    private let recorder = DictationRecorder()
    private let pathMonitor = NWPathMonitor()
    private var liveActivity: Activity<FlowActivityAttributes>?
    private var audioPlayer: AVAudioPlayer?
    private var meterTimer: Timer?
    private var idleTimer: Timer?
    private var activeRequestID: String?
    private var activeSource: AudioSourceKind = .iPhoneApp
    private var activeSaveToNotes = false
    private var activeStreamer: (any RealtimeTranscriptionStreamer)?
    private var releaseMicAfterRecording = false
    private(set) var meetingCaptureActive = false
    private var startingRecording = false
    private var checkingMicrophone = false
    private var retryingOffline = false

    static let maxRecordingSeconds: Double = 1200 // 20 minutes
    /// Peak sample below this (about -40 dBFS) for a whole recording is treated as silence.
    static let silencePeakThreshold: Float = 0.01

    public static func open() throws -> SessionHost {
        try SessionHost(database: FlowDatabase.defaultDatabase())
    }

    private init(database db: FlowDatabase) {
        self.database = db
        self.coordinator = DictationCoordinator(database: db, vault: vault)
        self.appGroup = AppGroup.probe()
        self.microphone = DictationRecorder.microphoneStatus()
        super.init()

        idleTimeoutMinutes = db.getSettingInt("ios_idle_timeout_minutes", default: 60)
        if let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            do {
                if try OwnerQuickText.consumeIfRequested(in: db, directory: cache) {
                    statusMessage = "Quick Text is ready in Library."
                }
            } catch { lastError = "Check the Quick Text shortcut for conflicts in Library." }
        }
        try? db.runRetentionSweep(audioDays: 14, historyDays: 30)
        reloadAll()

        NotificationCenter.default.addObserver(forName: .personalFlowStartSession, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.startFlowSession() }
        }
        NotificationCenter.default.addObserver(forName: .personalFlowStartQuickNote, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.startInAppRecording(saveToNotes: true) }
        }

        // A call, Siri, or another app's audio stops the warm engine. When iOS hands the
        // session back, restart it right away (allowed for a background-audio app at that
        // moment) so the warm session can resume.
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.ended.rawValue else { return }
            Task { @MainActor in self?.recoverWarmEngine() }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.checkingMicrophone, self.isSessionWarm, self.activity == .idle else { return }
                self.recorder.refreshTapIfRouteChanged()
            }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.recoverWarmEngine() }
        }

        pathMonitor.pathUpdateHandler = { [weak self] path in
            if path.status == .satisfied {
                Task { @MainActor in
                    await self?.retryOfflinePending()
                }
            }
        }
        pathMonitor.start(queue: DispatchQueue.global(qos: .utility))

        Task { await Self.endAllActivities() }

        if config.hasSyncConfig {
            Task { await syncNow() }
        }
    }

    private func reloadHistory(includeNotes: Bool = true) {
        stats = database.computeStats()
        history = database.listHistory(limit: 250)
        if includeNotes { notes = database.listNotes() }
    }

    @discardableResult
    func toggleNotePin(_ current: QuickNote) -> Bool {
        var note = current
        note.pinned.toggle()
        note.updatedAt = Date()
        do {
            guard try database.replaceNote(note, ifUnchanged: current) else {
                notes = database.listNotes()
                lastError = "This note changed elsewhere. Refresh and try again."
                return false
            }
            notes = database.listNotes()
            coordinator.triggerBackgroundSync()
            return true
        } catch {
            lastError = "The note could not be updated. Try again."
            return false
        }
    }

    func reloadAll() {
        reloadHistory()
        config = vault.loadConfig()
        reloadVocabulary()
        snippets = database.listSnippets()
        tones = database.listTones()
        transforms = database.listTransforms()
        lastSyncAt = database.getSetting("last_sync_at") ?? "Never"
        profileExpiresAt = Self.installedProfileExpiry
            ?? database.getSetting("iphone_profile_expires_at").flatMap { ISO8601DateFormatter().date(from: $0) }
    }

    // Signing changes replace the app bundle. Read it once for this process.
    private static let installedProfileExpiry = embeddedProfileExpiry()

    func requestMicrophone() async {
        _ = await DictationRecorder.requestMicrophone()
        microphone = DictationRecorder.microphoneStatus()
    }

    public func handleIncomingURL(_ url: URL) {
        guard url.scheme == KeyboardAppRoute.scheme else { return }
        if let tab = AppTab.keyboardDestination(for: url) {
            selectedTab = tab
            return
        }
        switch url.host {
        case "start-flow":
            Task { await startFlowSession() }
        case "stop-flow":
            stopFlowSession()
        case "quick-note":
            Task { await startInAppRecording(saveToNotes: true) }
        default:
            break
        }
    }

    // MARK: - 1-Hour Warm Flow Session + Live Activity

    func beginMicrophoneCheck() -> Bool {
        guard !meetingCaptureActive, !checkingMicrophone, !startingRecording, activity == .idle,
              activeRequestID == nil, audioPlayer?.isPlaying != true else { return false }
        checkingMicrophone = true
        if isSessionWarm { recorder.stopEngine() }
        return true
    }

    func endMicrophoneCheck() {
        guard checkingMicrophone else { return }
        checkingMicrophone = false
        microphone = DictationRecorder.microphoneStatus()
        // Preserve the existing expiry. A six-second test must not start a warm session.
        if isSessionWarm {
            if let expiry = sessionExpiresAt, expiry <= Date() { stopFlowSession() }
            else { recoverWarmEngine() }
        }
    }

    /// Reserves the microphone for meeting capture after any warm session is released.
    func beginMeetingCapture() -> Bool {
        guard !meetingCaptureActive, !startingRecording, !checkingMicrophone, activity == .idle else { return false }
        if audioPlayer?.isPlaying == true { audioPlayer?.stop(); playingHistoryID = nil }
        meetingCaptureActive = true
        if isSessionWarm { stopFlowSession() }
        return true
    }

    func endMeetingCapture() {
        meetingCaptureActive = false
    }

    func startFlowSession() async {
        guard !meetingCaptureActive, !checkingMicrophone, activity == .idle else { return }
        lastError = nil
        if microphone != .granted {
            await requestMicrophone()
        }
        guard !meetingCaptureActive, !checkingMicrophone, activity == .idle else { return }
        guard microphone == .granted else {
            lastError = "Microphone permission is required."
            return
        }

        do {
            try recorder.restartEngineIfNeeded()
        } catch {
            lastError = "Audio session failed: \(error.localizedDescription)"
            return
        }

        isSessionWarm = true
        refreshIdleExpiry()
        statusMessage = nil
        await startOrUpdateLiveActivity(phase: "warm", statusText: "Flow Ready for Keyboard", elapsed: 0)
    }

    func stopFlowSession() {
        if activity == .recording(isQuickNote: false) || activity == .recording(isQuickNote: true) {
            cancelRecording()
        }
        idleTimer?.invalidate()
        idleTimer = nil
        isSessionWarm = false
        sessionExpiresAt = nil
        if !checkingMicrophone { recorder.stopEngine() }
        Task { await endLiveActivity() }
        statusMessage = nil
    }

    private func recoverWarmEngine() {
        guard !checkingMicrophone, isSessionWarm, activity == .idle else { return }
        do {
            try recorder.restartEngineIfNeeded()
        } catch {
            // A later in-app recording reports whether the session can restart.
        }
    }

    private func releaseMicIfOnlyForThisRecording() {
        guard releaseMicAfterRecording else { return }
        releaseMicAfterRecording = false
        stopFlowSession()
    }

    private func refreshIdleExpiry() {
        guard isSessionWarm, activity == .idle else { return }
        let exp = Date().addingTimeInterval(TimeInterval(idleTimeoutMinutes) * 60)
        sessionExpiresAt = exp
        idleTimer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: TimeInterval(idleTimeoutMinutes) * 60, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.sessionExpiresAt == exp, self.activity == .idle else { return }
                self.stopFlowSession()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        idleTimer = t
    }

    // MARK: - In-app recording

    func startInAppRecording(saveToNotes: Bool) async {
        // A second URL or widget action may arrive while permissions or Live Activity start.
        guard !meetingCaptureActive, !checkingMicrophone, activity == .idle, !startingRecording else { return }
        startingRecording = true
        defer { startingRecording = false }
        if !isSessionWarm {
            await startFlowSession()
            // Started only for this recording: release the mic when it is done, so other apps'
            // audio is not left quieter for the next hour.
            releaseMicAfterRecording = isSessionWarm
        }
        guard isSessionWarm else { return }
        let reqID = UUID().uuidString.lowercased()
        beginRecording(requestID: reqID, source: saveToNotes ? .iPhoneNote : .iPhoneApp, saveToNotes: saveToNotes)
    }

    func stopInAppRecording() {
        guard let reqID = activeRequestID else { return }
        finishRecording(requestID: reqID)
    }

    func cancelRecording() {
        guard activeRequestID != nil else { return }
        activeRequestID = nil
        activeStreamer?.cancel()
        activeStreamer = nil
        meterTimer?.invalidate()
        meterTimer = nil
        recorder.cancelRecording()
        activity = .idle
        recordedSeconds = 0
        releaseMicIfOnlyForThisRecording()
        refreshIdleExpiry()
        Task { await startOrUpdateLiveActivity(phase: "warm", statusText: "Flow Ready", elapsed: 0) }
    }

    private func beginRecording(requestID: String, source: AudioSourceKind, saveToNotes: Bool) {
        guard activity == .idle else { return }
        activeRequestID = requestID
        activeSource = source
        activeSaveToNotes = saveToNotes
        recordedSeconds = 0
        lastError = nil

        let streamer = coordinator.startStreamingSession()
        activeStreamer = streamer

        let audioURL = database.recordingsDirectory.appendingPathComponent("\(requestID).wav")
        do {
            // Never re-set the category on a live session: changing options while in the
            // background is what iOS rejects with '!int' (OSStatus 560557684).
            try recorder.restartEngineIfNeeded()
            recorder.refreshTapIfRouteChanged()
            try recorder.beginRecording(to: audioURL) { pcmChunk in
                streamer?.enqueuePCM16_16kHz(pcmChunk)
            }
        } catch {
            activeStreamer?.cancel()
            activeStreamer = nil
            activeRequestID = nil
            if UIApplication.shared.applicationState != .active {
                // iOS cannot restart this microphone session from the background.
                lastError = "The microphone session was interrupted. Open Personal Flow and try again."
                releaseMicAfterRecording = false
                stopFlowSession()
                return
            }
            lastError = "Mic start failed: \(error.localizedDescription)"
            releaseMicIfOnlyForThisRecording()
            return
        }

        // An old idle deadline must never cancel a recording already in progress.
        idleTimer?.invalidate()
        idleTimer = nil
        sessionExpiresAt = nil
        activity = .recording(isQuickNote: saveToNotes)
        startMetering(requestID: requestID)
        Task { await startOrUpdateLiveActivity(phase: "recording", statusText: saveToNotes ? "Recording Note…" : "Listening…", elapsed: 0) }
    }

    private func finishRecording(requestID: String) {
        guard activeRequestID == requestID else { return }
        meterTimer?.invalidate()
        meterTimer = nil

        let audioURL = database.recordingsDirectory.appendingPathComponent("\(requestID).wav")
        let summary = recorder.finishRecording()
        let durationMS = max(200, Int((summary?.seconds ?? recordedSeconds) * 1000))

        // Silence guard: if the mic delivered no audio, or only near-silence, paste nothing.
        // Sending silence on to a transcriber is how invented sentences get pasted.
        let capturedSeconds = summary?.seconds ?? 0
        let incomplete = summary?.complete != true
        if incomplete || capturedSeconds < 0.3 || recorder.lastRecordingPeak < Self.silencePeakThreshold {
            activeStreamer?.cancel()
            activeStreamer = nil
            activeRequestID = nil
            try? FileManager.default.removeItem(at: audioURL)
            activity = .idle
            let message = capturedSeconds < 0.3
                ? "The mic didn't pick up any audio. Nothing was pasted. If this repeats, tap Stop Flow, then Start Flow."
                : "Didn't hear any speech. Nothing was pasted."
            lastError = incomplete ? "The recording could not be saved completely. Please record again." : message
            Task { await startOrUpdateLiveActivity(phase: "warm", statusText: "Flow Ready", elapsed: 0) }
            releaseMicIfOnlyForThisRecording()
            refreshIdleExpiry()
            return
        }

        activity = .processing
        Task { await startOrUpdateLiveActivity(phase: "processing", statusText: "Polishing…", elapsed: Int(recordedSeconds)) }

        let src = activeSource
        let isNote = activeSaveToNotes
        let tone = activeToneID
        let streamer = activeStreamer
        activeStreamer = nil
        activeRequestID = nil
        releaseMicIfOnlyForThisRecording()

        Task {
            do {
                _ = try await coordinator.processRecording(
                    requestID: requestID,
                    audioURL: audioURL,
                    source: src,
                    durationMS: durationMS,
                    toneOverrideID: tone,
                    saveToNotes: isNote,
                    activeStreamer: streamer
                )
                lastError = nil
            } catch {
                lastError = error.localizedDescription
            }
            reloadHistory(includeNotes: isNote)
            activity = .idle
            refreshIdleExpiry()
            await startOrUpdateLiveActivity(phase: "warm", statusText: "Flow Ready", elapsed: 0)
        }
    }

    private func startMetering(requestID: String) {
        meterTimer?.invalidate()
        // Only whole seconds are shown. Audio delivery and file duration use the recorder's frames.
        let started = ProcessInfo.processInfo.systemUptime
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.activeRequestID == requestID else { return }
                self.recordedSeconds = ProcessInfo.processInfo.systemUptime - started
                if self.recordedSeconds >= Self.maxRecordingSeconds {
                    self.finishRecording(requestID: requestID)
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        meterTimer = t
    }

    // MARK: - Sync & Keychain Actions

    func applyQRCode(_ qrString: String) throws {
        let payload = try QRProvisioningPayload.decode(from: qrString)
        let current = try vault.loadConfigOrThrow()
        let next = payload.applying(to: current)
        try vault.saveConfig(next)
        reloadAll()
        statusMessage = "Provisioned from Mac! Syncing your library…"
        Task { await syncNow() }
    }

    func saveConfig(_ newConfig: CloudConfig) {
        do {
            try vault.saveConfig(newConfig)
            config = newConfig
            lastError = nil
        } catch {
            lastError = "Could not save settings. \(error.localizedDescription)"
        }
    }

    func syncNow() async {
        guard !isSyncing, config.hasSyncConfig else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            _ = try await coordinator.sync.syncNow(database: database, config: config)
            reloadAll()
        } catch {
            lastError = "Sync: \(error.localizedDescription)"
        }
    }

    func retryRecording(id: String) async {
        do {
            _ = try await coordinator.retryFailedItem(id: id)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
        reloadHistory()
    }

    func retryOfflinePending() async {
        guard !retryingOffline else { return }
        retryingOffline = true
        defer { retryingOffline = false }
        let failed = database.listRetryableHistory(limit: 50)
        for item in failed {
            _ = try? await coordinator.retryFailedItem(id: item.id)
        }
        if !failed.isEmpty { reloadHistory() }
    }

    func reloadVocabulary() {
        vocabulary = database.listVocabulary()
    }

    func addVocabulary(wrong: String, correct: String) -> Bool {
        guard !wrong.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        do {
            try saveLibraryWord(correct, replacing: wrong)
            return true
        } catch {
            return false
        }
    }

    func saveLibraryWord(_ word: String, replacing wrong: String) throws {
        try database.saveLibraryWord(word, replacing: wrong)
        reloadVocabulary()
        coordinator.triggerBackgroundSync()
    }

    func removeLibraryEntry(_ entry: VocabEntry) throws {
        try database.removeLibraryEntry(entry)
        reloadVocabulary()
        coordinator.triggerBackgroundSync()
    }

    func addSnippet(trigger: String, expansion: String) -> Bool {
        let trigger = trigger.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trigger.isEmpty, !expansion.isEmpty else { return false }
        do {
            try database.upsertSnippet(SnippetEntry(trigger: trigger, expansion: expansion))
            snippets = database.listSnippets()
        } catch {
            return false
        }
        coordinator.triggerBackgroundSync()
        return true
    }

    var recoveryItems: [HistoryItem] {
        history.filter(PhoneHistoryPresentation.needsRecovery)
    }

    func saveEditedNote(_ text: String) -> Bool {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return false }
        do {
            try database.upsertNote(QuickNote(title: String(body.prefix(60)), body: body))
            reloadHistory()
            coordinator.triggerBackgroundSync()
            return true
        } catch {
            return false
        }
    }

    func saveSnippet(_ entry: SnippetEntry) -> Bool {
        do {
            try database.upsertSnippet(entry)
            snippets = database.listSnippets()
            coordinator.triggerBackgroundSync()
            return true
        } catch {
            return false
        }
    }

    func deleteSnippet(_ entry: SnippetEntry) {
        var removed = entry
        removed.deletedAt = Date()
        removed.updatedAt = Date()
        if !saveSnippet(removed) { lastError = "The snippet couldn’t be removed. Try again." }
    }

    func toggleAudioPlayback(for item: HistoryItem) {
        guard !meetingCaptureActive, !checkingMicrophone else { return }
        if playingHistoryID == item.id {
            audioPlayer?.stop()
            playingHistoryID = nil
            return
        }
        guard let rel = item.audioRelPath else { return }
        let url = database.recordingsDirectory.appendingPathComponent(rel)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        if let player = try? AVAudioPlayer(contentsOf: url) {
            player.delegate = self
            player.play()
            audioPlayer = player
            playingHistoryID = item.id
        }
    }

    nonisolated public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.playingHistoryID = nil }
    }

    private func startOrUpdateLiveActivity(phase: String, statusText: String, elapsed: Int) async {
        // No session holding the mic (e.g. it was released after a Quick Note): no Live Activity.
        guard isSessionWarm, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let toneName = tones.first(where: { $0.id == activeToneID })?.name ?? "Smart Auto"
        let state = FlowActivityAttributes.ContentState(
            phase: phase,
            statusText: statusText,
            toneName: toneName,
            elapsedSeconds: elapsed,
            expiresAt: sessionExpiresAt ?? Date().addingTimeInterval(3600)
        )
        let content = ActivityContent(state: state, staleDate: sessionExpiresAt)
        if let existing = liveActivity ?? Activity<FlowActivityAttributes>.activities.first {
            liveActivity = existing
            let targetID = existing.id
            await Self.updateActivity(id: targetID, content: content)
        } else {
            do {
                liveActivity = try Activity.request(
                    attributes: FlowActivityAttributes(),
                    content: content,
                    pushType: nil
                )
            } catch {
                // Non-fatal on simulator or if user disabled Live Activities.
            }
        }
    }

    private func endLiveActivity() async {
        await Self.endAllActivities()
        liveActivity = nil
    }

    private nonisolated static func updateActivity(id: String, content: ActivityContent<FlowActivityAttributes.ContentState>) async {
        if let act = Activity<FlowActivityAttributes>.activities.first(where: { $0.id == id }) {
            await act.update(content)
        }
    }

    private nonisolated static func endAllActivities() async {
        for act in Activity<FlowActivityAttributes>.activities {
            await act.end(nil, dismissalPolicy: .immediate)
        }
    }

    private static func embeddedProfileExpiry() -> Date? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let str = String(data: data, encoding: .isoLatin1),
              let startRange = str.range(of: "<?xml"),
              let endRange = str.range(of: "</plist>") else {
            return nil
        }
        let plistStr = String(str[startRange.lowerBound..<endRange.upperBound])
        guard let plistData = plistStr.data(using: .utf8),
              let dict = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else {
            return nil
        }
        return dict["ExpirationDate"] as? Date
    }
}
#endif

/// The app's tabs, so a URL can pick one.
enum AppTab: Hashable, Sendable {
    case home, notes, history, library, settings

    #if os(iOS)
    static func keyboardDestination(for url: URL) -> AppTab? {
        switch KeyboardAppRoute(url: url) {
        case .home: return .home
        case .settings, .setup: return .settings
        case nil: return nil
        }
    }
    #endif
}
