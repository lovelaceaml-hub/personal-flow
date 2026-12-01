#if os(iOS)
import ActivityKit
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

    public private(set) var appGroup: AppGroup.Probe
    public private(set) var microphone: AVAudioApplication.recordPermission
    public private(set) var isSessionWarm = false
    public private(set) var sessionExpiresAt: Date?
    public private(set) var activeToneID: String = "auto"
    public private(set) var activity: ActivityState = .idle
    public private(set) var recordedSeconds: Double = 0
    public private(set) var inputLevel: Float = 0
    public private(set) var livePartialTranscript: String = ""
    public private(set) var lastError: String?
    public private(set) var statusMessage: String?

    public private(set) var stats = DictationStats()
    public private(set) var history: [HistoryItem] = []
    public private(set) var notes: [QuickNote] = []
    public private(set) var vocabulary: [VocabEntry] = []
    public private(set) var snippets: [SnippetEntry] = []
    public private(set) var tones: [ToneProfile] = []
    public private(set) var transforms: [TransformSpec] = []
    public private(set) var config = CloudConfig()
    public private(set) var lastSyncAt: String = "Never"
    public private(set) var isSyncing = false
    public private(set) var profileExpiresAt: Date?
    public private(set) var playingHistoryID: String?
    /// The app's visible tab. `personalflow://settings` (the keyboard's gear key) sets it.
    public var selectedTab: AppTab = .home
    public var idleTimeoutMinutes: Int = 60 {
        didSet { try? database.setSettings(["ios_idle_timeout_minutes": "\(idleTimeoutMinutes)"]) }
    }

    public enum ActivityState: Equatable, Sendable {
        case idle
        case recording(isQuickNote: Bool)
        case processing
    }

    // MARK: - Collaborators

    public let vault = KeychainVault()
    public let database: FlowDatabase
    public let coordinator: DictationCoordinator
    private let recorder = DictationRecorder(policy: .app)
    private let pathMonitor = NWPathMonitor()
    private var liveActivity: Activity<FlowActivityAttributes>?
    private var audioPlayer: AVAudioPlayer?
    private var meterTimer: Timer?
    private var idleTimer: Timer?
    private var activeRequestID: String?
    private var activeSource: AudioSourceKind = .iPhoneApp
    private var activeSaveToNotes = false
    private var lastProcessedCommandID: String?
    private var activeStreamer: (any RealtimeTranscriptionStreamer)?
    private var releaseMicAfterRecording = false

    public static let maxRecordingSeconds: Double = 1200 // 20 minutes
    /// Peak sample below this (about -40 dBFS) for a whole recording is treated as silence.
    static let silencePeakThreshold: Float = 0.01

    public override init() {
        let db = (try? FlowDatabase.defaultDatabase()) ?? (try! FlowDatabase(rootDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("pf-ios-fallback")))
        self.database = db
        self.coordinator = DictationCoordinator(database: db, vault: vault)
        self.appGroup = AppGroup.probe()
        self.microphone = DictationRecorder.microphoneStatus()
        super.init()

        idleTimeoutMinutes = db.getSettingInt("ios_idle_timeout_minutes", default: 60)
        reloadAll()
        try? db.runRetentionSweep(audioDays: 14, historyDays: 30)

        DarwinNotification.recordStart.observe { [weak self] in
            Task { @MainActor in
                self?.handleKeyboardCommandFile()
            }
        }

        NotificationCenter.default.addObserver(forName: .personalFlowStartSession, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.startFlowSession() }
        }
        NotificationCenter.default.addObserver(forName: .personalFlowStartQuickNote, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.startInAppRecording(saveToNotes: true) }
        }

        // A call, Siri, or another app's audio stops the warm engine. When iOS hands the
        // session back, restart it right away (allowed for a background-audio app at that
        // moment) so the next keyboard tap still works without reopening the app.
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.ended.rawValue else { return }
            Task { @MainActor in self?.recoverWarmEngine() }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isSessionWarm, self.activity == .idle else { return }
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

        writeSessionSnapshot(phase: .asleep)
        Task { await Self.endAllActivities() }

        if config.hasSyncConfig {
            Task { await syncNow() }
        }
    }

    public func reloadAll() {
        config = vault.loadConfig()
        stats = database.computeStats()
        history = database.listHistory(limit: 250)
        notes = database.listNotes()
        vocabulary = database.listVocabulary()
        snippets = database.listSnippets()
        tones = database.listTones()
        transforms = database.listTransforms()
        lastSyncAt = database.getSetting("last_sync_at") ?? "Never"
        if let expStr = database.getSetting("iphone_profile_expires_at") {
            profileExpiresAt = ISO8601DateFormatter().date(from: expStr)
        }
        if profileExpiresAt == nil, let embedded = Self.embeddedProfileExpiry() {
            profileExpiresAt = embedded
        }
    }

    public func requestMicrophone() async {
        _ = await DictationRecorder.requestMicrophone()
        microphone = DictationRecorder.microphoneStatus()
    }

    public func handleIncomingURL(_ url: URL) {
        guard url.scheme == "personalflow" else { return }
        switch url.host {
        case "start-flow":
            Task { await startFlowSession() }
        case "stop-flow":
            stopFlowSession()
        case "quick-note":
            Task { await startInAppRecording(saveToNotes: true) }
        case "settings", "setup":
            selectedTab = .settings
        default:
            break
        }
    }

    // MARK: - 1-Hour Warm Flow Session + Live Activity

    public func startFlowSession() async {
        lastError = nil
        if microphone != .granted {
            await requestMicrophone()
        }
        guard microphone == .granted else {
            lastError = "Microphone permission is required."
            return
        }

        do {
            try activateWarmAudioSession(ducking: false)
            try recorder.startEngine()
        } catch {
            lastError = "Audio session failed: \(error.localizedDescription)"
            return
        }

        isSessionWarm = true
        refreshIdleExpiry()
        statusMessage = nil
        writeSessionSnapshot(phase: .warmIdle)
        await startOrUpdateLiveActivity(phase: "warm", statusText: "Flow Ready for Keyboard", elapsed: 0)
    }

    public func stopFlowSession() {
        if activity == .recording(isQuickNote: false) || activity == .recording(isQuickNote: true) {
            cancelRecording()
        }
        idleTimer?.invalidate()
        idleTimer = nil
        isSessionWarm = false
        sessionExpiresAt = nil
        recorder.stopEngine()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        writeSessionSnapshot(phase: .asleep)
        Task { await endLiveActivity() }
        statusMessage = nil
    }

    private func recoverWarmEngine() {
        guard isSessionWarm, activity == .idle else { return }
        do {
            try recorder.restartEngineIfNeeded()
        } catch {
            // Leave it; beginRecording reports the lost session if the keyboard asks.
        }
    }

    private func releaseMicIfOnlyForThisRecording() {
        guard releaseMicAfterRecording else { return }
        releaseMicAfterRecording = false
        stopFlowSession()
    }

    private func refreshIdleExpiry() {
        let exp = Date().addingTimeInterval(TimeInterval(idleTimeoutMinutes) * 60)
        sessionExpiresAt = exp
        idleTimer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: TimeInterval(idleTimeoutMinutes) * 60, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.stopFlowSession()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        idleTimer = t
    }

    private func activateWarmAudioSession(ducking: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        let opts: AVAudioSession.CategoryOptions = ducking
            ? [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP, .duckOthers]
            : [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP, .mixWithOthers]
        try session.setCategory(.playAndRecord, mode: .default, options: opts)
        try session.setActive(true)
    }

    // MARK: - Recording (In-App & Keyboard-Triggered)

    public func startInAppRecording(saveToNotes: Bool) async {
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

    public func stopInAppRecording() {
        guard let reqID = activeRequestID else { return }
        finishRecording(requestID: reqID)
    }

    public func cancelRecording() {
        guard let reqID = activeRequestID else { return }
        activeRequestID = nil
        activeStreamer?.cancel()
        activeStreamer = nil
        livePartialTranscript = ""
        meterTimer?.invalidate()
        meterTimer = nil
        recorder.cancelRecording()
        activity = .idle
        inputLevel = 0
        recordedSeconds = 0
        releaseMicIfOnlyForThisRecording()
        writeSessionSnapshot(phase: isSessionWarm ? .warmIdle : .asleep)
        Task { await startOrUpdateLiveActivity(phase: "warm", statusText: "Flow Ready", elapsed: 0) }
        _ = reqID
    }

    private func handleKeyboardCommandFile() {
        guard let container = AppGroup.containerURL() else { return }
        let dir = container.appendingPathComponent("commands", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter({ $0.pathExtension == "json" })
            .sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) else {
            return
        }
        for fileURL in files {
            let data = try? Data(contentsOf: fileURL)
            try? FileManager.default.removeItem(at: fileURL)
            guard let data,
                  let cmd = try? ContractCoding.decoder.decode(KeyboardCommandEnvelope.self, from: data) else {
                continue
            }
            if cmd.id == lastProcessedCommandID { continue }
            lastProcessedCommandID = cmd.id

            if let toneID = cmd.toneID, !toneID.isEmpty {
                activeToneID = toneID
            }

            switch cmd.action {
            case .startRecording:
                guard let reqID = cmd.requestID else { continue }
                refreshIdleExpiry()
                beginRecording(requestID: reqID, source: .iPhoneKeyboard, saveToNotes: false)
            case .stopRecording:
                guard let reqID = cmd.requestID else { continue }
                finishRecording(requestID: reqID)
            case .cancelRecording:
                cancelRecording()
            case .setTone:
                writeSessionSnapshot(phase: isSessionWarm ? .warmIdle : .asleep)
            }
        }
    }

    private func beginRecording(requestID: String, source: AudioSourceKind, saveToNotes: Bool) {
        guard activity == .idle else { return }
        activeRequestID = requestID
        activeSource = source
        activeSaveToNotes = saveToNotes
        recordedSeconds = 0
        livePartialTranscript = ""
        lastError = nil

        let streamer = coordinator.startStreamingSession { [weak self] partial in
            Task { @MainActor in
                guard let self else { return }
                self.livePartialTranscript = partial
                if self.activeRequestID == requestID {
                    self.writeSessionSnapshot(phase: .recording, requestID: requestID)
                }
            }
        }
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
            if UIApplication.shared.applicationState != .active {
                // iOS will not start a microphone from the background. The warm session was
                // lost (usually another app or a call took the mic), so put the keyboard back
                // on "Start Flow" instead of leaving it on a dead session.
                lastError = "Flow was paused by another app's audio. Open Personal Flow and tap Start Flow."
                isSessionWarm = false
                sessionExpiresAt = nil
                writeSessionSnapshot(phase: .failed, requestID: requestID, errorMessage: lastError)
                activeRequestID = nil
                Task { await endLiveActivity() }
                return
            }
            lastError = "Mic start failed: \(error.localizedDescription)"
            writeSessionSnapshot(phase: .failed, requestID: requestID, errorMessage: lastError)
            activeRequestID = nil
            return
        }

        activity = .recording(isQuickNote: saveToNotes)
        startMetering(requestID: requestID)
        writeSessionSnapshot(phase: .recording, requestID: requestID)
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
        if capturedSeconds < 0.3 || recorder.lastRecordingPeak < Self.silencePeakThreshold {
            activeStreamer?.cancel()
            activeStreamer = nil
            activeRequestID = nil
            livePartialTranscript = ""
            try? FileManager.default.removeItem(at: audioURL)
            activity = .idle
            let message = capturedSeconds < 0.3
                ? "The mic didn't pick up any audio. Nothing was pasted. If this repeats, tap Stop Flow, then Start Flow."
                : "Didn't hear any speech. Nothing was pasted."
            lastError = message
            writeSessionSnapshot(phase: .failed, requestID: requestID, errorMessage: message)
            Task { await startOrUpdateLiveActivity(phase: "warm", statusText: "Flow Ready", elapsed: 0) }
            releaseMicIfOnlyForThisRecording()
            return
        }

        activity = .processing
        writeSessionSnapshot(phase: .processing, requestID: requestID)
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
                let res = try await coordinator.processRecording(
                    requestID: requestID,
                    audioURL: audioURL,
                    source: src,
                    durationMS: durationMS,
                    toneOverrideID: tone,
                    saveToNotes: isNote,
                    activeStreamer: streamer
                )
                reloadAll()
                activity = .idle
                refreshIdleExpiry()
                writeSessionSnapshot(phase: .ready, requestID: requestID, resultText: res.text, rawText: res.rawText)
                await startOrUpdateLiveActivity(phase: "warm", statusText: "Flow Ready", elapsed: 0)
            } catch let err as CloudError {
                reloadAll()
                activity = .idle
                lastError = err.message
                writeSessionSnapshot(phase: .failed, requestID: requestID, errorMessage: err.message)
                await startOrUpdateLiveActivity(phase: "warm", statusText: "Flow Ready", elapsed: 0)
            } catch {
                reloadAll()
                activity = .idle
                lastError = error.localizedDescription
                writeSessionSnapshot(phase: .failed, requestID: requestID, errorMessage: error.localizedDescription)
                await startOrUpdateLiveActivity(phase: "warm", statusText: "Flow Ready", elapsed: 0)
            }
        }
    }

    private func startMetering(requestID: String) {
        meterTimer?.invalidate()
        let started = Date()
        let t = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.activeRequestID == requestID else { return }
                self.recordedSeconds = Date().timeIntervalSince(started)
                self.inputLevel = self.recorder.inputLevel
                self.writeSessionSnapshot(phase: .recording, requestID: requestID)
                if self.recordedSeconds >= Self.maxRecordingSeconds {
                    self.finishRecording(requestID: requestID)
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        meterTimer = t
    }

    // MARK: - Sync & Keychain Actions

    public func applyQRCode(_ qrString: String) throws {
        let payload = try QRProvisioningPayload.decode(from: qrString)
        let current = try vault.loadConfigOrThrow()
        let next = payload.applying(to: current)
        try vault.saveConfig(next)
        reloadAll()
        statusMessage = "Provisioned from Mac! Syncing your library…"
        Task { await syncNow() }
    }

    public func saveConfig(_ newConfig: CloudConfig) {
        try? vault.saveConfig(newConfig)
        reloadAll()
    }

    public func syncNow() async {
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

    public func retryOfflinePending() async {
        let failed = database.listRetryableHistory(limit: 50)
        for item in failed {
            _ = try? await coordinator.retryFailedItem(id: item.id)
        }
        if !failed.isEmpty { reloadAll() }
    }

    public func addVocabulary(wrong: String, correct: String) {
        guard !wrong.isEmpty, !correct.isEmpty else { return }
        try? database.upsertVocabulary(VocabEntry(wrong: wrong, correct: correct))
        reloadAll()
        coordinator.triggerBackgroundSync()
    }

    public func addSnippet(trigger: String, expansion: String) {
        guard !trigger.isEmpty, !expansion.isEmpty else { return }
        try? database.upsertSnippet(SnippetEntry(trigger: trigger, expansion: expansion))
        reloadAll()
        coordinator.triggerBackgroundSync()
    }

    public func toggleAudioPlayback(for item: HistoryItem) {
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

    // MARK: - App Group Snapshot & Live Activity

    private func writeSessionSnapshot(
        phase: KeyboardSessionSnapshot.Phase,
        requestID: String? = nil,
        resultText: String? = nil,
        rawText: String? = nil,
        errorMessage: String? = nil
    ) {
        guard let container = AppGroup.containerURL() else { return }
        let snap = KeyboardSessionSnapshot(
            phase: phase,
            requestID: requestID ?? activeRequestID,
            activeToneID: activeToneID,
            inputLevel: inputLevel,
            elapsedSeconds: recordedSeconds,
            sessionExpiresAt: sessionExpiresAt,
            resultText: resultText,
            rawText: rawText,
            partialTranscript: phase == .recording ? livePartialTranscript : nil,
            errorMessage: errorMessage,
            updatedAt: Date()
        )
        let url = container.appendingPathComponent("flow-session-v2.json", isDirectory: false)
        if let data = try? ContractCoding.encoder.encode(snap) {
            try? AppGroupIO.writeAtomically(data, to: url)
            DarwinNotification.envelopeUpdated.post()
        }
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
public enum AppTab: Hashable, Sendable {
    case home, notes, history, library, settings
}
