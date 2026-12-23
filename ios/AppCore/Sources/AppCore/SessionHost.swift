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
    private var noteActivity = NoteActivity()
    var activity: NoteActivity.State { noteActivity.state }
    private(set) var recordedSeconds: Double = 0
    /// What the recording bar says.
    private(set) var messages = RecordingMessages()

    private(set) var stats = DictationStats()
    private(set) var history: [HistoryItem] = []
    /// Changes whenever History is read again, so a search on screen can refresh too.
    private(set) var historyRevision = 0
    private(set) var notes: [QuickNote] = []
    private(set) var vocabulary: [VocabEntry] = []
    private(set) var snippets: [SnippetEntry] = []
    private(set) var tones: [ToneProfile] = []
    private(set) var config = CloudConfig()
    /// The Keychain refused a read. The keys still exist, so nothing should ask for new ones.
    private(set) var keysUnavailable = false
    private(set) var lastSyncAt: String = "Never"
    private(set) var isSyncing = false
    private(set) var syncError: String?
    private(set) var profileExpiresAt: Date?
    private(set) var playingHistoryID: String?
    /// The app's visible tab. `personalflow://settings` (the keyboard's gear key) sets it.
    var selectedTab: AppTab = .home

    // MARK: - Collaborators

    let vault = KeychainVault()
    let database: FlowDatabase
    let coordinator: DictationCoordinator
    private let recorder = DictationRecorder()
    private let pathMonitor = NWPathMonitor()
    private var liveActivity: Activity<FlowActivityAttributes>?
    private var audioPlayer: AVAudioPlayer?
    private var meter: Task<Void, Never>?
    private var retentionWork: Task<Void, Never>?
    private var activeStreamer: (any RealtimeTranscriptionStreamer)?
    private(set) var meetingCaptureActive = false
    private var startingRecording = false
    private var checkingMicrophone = false
    private var retryingOffline = false

    private static let toneID = "auto"
    private static let setupMessage = "Set up from Mac. Syncing your library…"
    static let microphoneOff = "Personal Flow can’t use the microphone. Allow it in iPhone Settings."

    public static func open() throws -> SessionHost {
        try SessionHost(database: FlowDatabase.defaultDatabase())
    }

    private init(database db: FlowDatabase) {
        self.database = db
        self.coordinator = DictationCoordinator(database: db, vault: vault)
        self.appGroup = AppGroup.probe()
        self.microphone = DictationRecorder.microphoneStatus()
        super.init()

        if let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            do {
                if try OwnerQuickText.consumeIfRequested(in: db, directory: cache) {
                    messages.showNotice("Quick Text is ready in Library.")
                }
            } catch { messages.showProblem("Check the Quick Text shortcut for conflicts in Library.") }
        }
        coordinator.sweepIfDue()
        reloadAll()
        retentionWork = coordinator.sweepDaily { [weak self] in self?.activity == .idle }

        NotificationCenter.default.addObserver(forName: .personalFlowStartQuickNote, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.startQuickNote() }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.began.rawValue else { return }
            Task { @MainActor in self?.handle(.interrupted) }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handle(.audioReset) }
        }
        recorder.onInputChange = { [weak self] in self?.handle(.inputChanged) }

        pathMonitor.pathUpdateHandler = { [weak self] path in
            if path.status == .satisfied {
                Task { @MainActor in
                    await self?.retryOfflinePending()
                }
            }
        }
        pathMonitor.start(queue: DispatchQueue.global(qos: .utility))

        // Read now, so a note that starts right after launch keeps its own activity.
        let stale = Activity<FlowActivityAttributes>.activities.map(\.id)
        Task { await Self.endActivities(stale) }

        NotificationCenter.default.addObserver(forName: DictationCoordinator.syncDidFinish, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.syncFinished(error: self.coordinator.lastSyncError)
            }
        }
        coordinator.syncIfStale()
    }

    private func reloadHistory() {
        stats = database.computeStats()
        history = database.listHistory(limit: 250)
        historyRevision += 1
        notes = database.listNotes()
    }

    /// Every retained item, not only the ones loaded for the list.
    func searchHistory(_ query: String) async -> [HistoryItem] {
        await Task.detached { [database] in database.searchHistory(query) }.value
    }

    /// Saves a changed or deleted note unless it changed since `original` was shown. Returns the
    /// reason when nothing was saved.
    func replaceNote(_ note: QuickNote, ifUnchanged original: QuickNote) -> String? {
        do {
            let saved = try database.replaceNote(note, ifUnchanged: original)
            notes = database.listNotes()
            guard saved else { return "This note changed on another device. Copy any text you need, then open it again." }
            coordinator.triggerBackgroundSync()
            return nil
        } catch {
            return "The note could not be saved. Try again."
        }
    }

    func toggleNotePin(_ current: QuickNote) -> String? {
        var note = current
        note.pinned.toggle()
        note.updatedAt = Date()
        return replaceNote(note, ifUnchanged: current)
    }

    func reloadAll() {
        reloadHistory()
        config = vault.loadConfig()
        // A failed read stays cached. iPhone never prompts for the Keychain, so asking again is safe.
        if vault.isUnavailable, let stored = try? vault.loadConfigOrThrow() { config = stored }
        keysUnavailable = vault.isUnavailable
        reloadVocabulary()
        snippets = database.listSnippets()
        tones = database.listTones()
        lastSyncAt = database.getSetting("last_sync_at") ?? "Never"
        profileExpiresAt = Self.installedProfileExpiry
            ?? database.getSetting("iphone_profile_expires_at").flatMap { ISO8601DateFormatter().date(from: $0) }
    }

    /// Runs each time the person returns to the app.
    func becameActive() {
        // Rows left unfinished by an earlier launch. The 15 minute grace protects a dictation the
        // keyboard may be running right now.
        if activity == .idle {
            try? database.recoverInterruptedRecordings()
            coordinator.sweepIfDue()
        }
        reloadAll()
        coordinator.syncIfStale()
        Task { await retryOfflinePending() }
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
        case "stop-flow":
            handle(.stopLink)
        case "quick-note":
            Task { await startQuickNote() }
        default:
            break
        }
    }

    // MARK: - Microphone ownership

    func beginMicrophoneCheck() -> Bool {
        guard !meetingCaptureActive, !checkingMicrophone, !startingRecording, activity == .idle,
              audioPlayer?.isPlaying != true else { return false }
        checkingMicrophone = true
        return true
    }

    func endMicrophoneCheck() {
        checkingMicrophone = false
        microphone = DictationRecorder.microphoneStatus()
    }

    /// Reserves the microphone for meeting capture.
    func beginMeetingCapture() -> Bool {
        guard !meetingCaptureActive, !startingRecording, !checkingMicrophone, activity == .idle else { return false }
        stopPlayback()
        meetingCaptureActive = true
        return true
    }

    func endMeetingCapture() {
        meetingCaptureActive = false
    }

    func dismissMessage() { messages.dismiss() }

    func retryFromBar(id: String) async {
        guard let reason = await retryRecording(id: id) else { return }
        messages.retried(id, stillFailing: reason)
    }

    // MARK: - Quick Note recording

    func startQuickNote() async {
        if let reason = NoteActivity.refusal(meeting: meetingCaptureActive, microphoneCheck: checkingMicrophone) {
            messages.showProblem(reason)
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }
        // A second URL or widget action may arrive while permission is being asked. An earlier note
        // that is still being transcribed does not need the microphone.
        guard noteActivity.canRecord, !startingRecording else { return }
        startingRecording = true
        defer { startingRecording = false }
        messages.clear()
        if microphone != .granted { await requestMicrophone() }
        guard microphone == .granted else {
            messages.showProblem(Self.microphoneOff)
            return
        }
        guard !meetingCaptureActive, !checkingMicrophone, noteActivity.canRecord else { return }
        stopPlayback()
        beginRecording()
    }

    func finishQuickNote() { finishRecording(.asked) }

    func cancelQuickNote() {
        guard let requestID = noteActivity.recording else { return }
        endCapture()?.cancel()
        switch RecordingPolicy.cancel(recorder.finish(), requestID: requestID, coordinator: coordinator) {
        case .dropped: break
        case .kept:
            messages.showNotice(RecordingMessages.cancelled, recordingID: requestID)
            reloadHistory()
        case .unsaved:
            messages.showProblem("Cancelled. The recording is saved but could not be added to History yet.")
        }
        noteActivity.stopRecording(transcribing: false)
        endLiveActivity()
    }

    private func handle(_ event: RecordingPolicy.Event) {
        switch RecordingPolicy.response(to: event, isRecording: activity == .recording) {
        case .ignore: break
        case .finish(let reason): finishRecording(reason)
        case .rebuildInput:
            do { try recorder.rebuildInput() } catch { finishRecording(.inputLost) }
        }
    }

    private func recordingURL(_ requestID: String) -> URL {
        database.recordingsDirectory.appendingPathComponent("\(requestID).wav")
    }

    private func beginRecording() {
        let requestID = UUID().uuidString.lowercased()
        let streamer = coordinator.startStreamingSession()
        do {
            try recorder.start(to: recordingURL(requestID), use: .note) { streamer?.enqueuePCM16_16kHz($0) }
        } catch {
            streamer?.cancel()
            messages.showProblem("The microphone could not start. Close other apps that use it, then try again.")
            return
        }
        activeStreamer = streamer
        recordedSeconds = 0
        noteActivity.startRecording(requestID)
        startMeter()
        startLiveActivity()
    }

    /// Clears the state of the current capture and returns its live stream.
    private func endCapture() -> (any RealtimeTranscriptionStreamer)? {
        defer { activeStreamer = nil }
        meter?.cancel()
        meter = nil
        return activeStreamer
    }

    private func finishRecording(_ reason: RecordingPolicy.EndReason) {
        guard let requestID = noteActivity.recording else { return }
        let streamer = endCapture()
        let captured = recorder.finish()
        let audioURL = recordingURL(requestID)

        let kept: Bool
        switch RecordingPolicy.outcome(of: captured) {
        case .transcribe:
            if let notice = reason.notice { messages.showNotice(notice, recordingID: requestID) }
            transcribe(requestID, audioURL: audioURL, seconds: captured?.seconds ?? 0, streamer: streamer)
            return
        case .keepForRetry(let code, let message):
            kept = keepForRetry(requestID, audioURL: audioURL, code: code, message: message)
        case .discard:
            kept = false
        }
        streamer?.cancel()
        if kept {
            if let notice = reason.notice { messages.showNotice(notice, recordingID: requestID) }
        } else {
            try? FileManager.default.removeItem(at: audioURL)
            messages.showProblem("The microphone didn’t pick up any audio, so no note was saved. Try again.")
        }
        noteActivity.stopRecording(transcribing: false)
        endLiveActivity()
    }

    /// Returns false when there was too little audio to be speech.
    private func keepForRetry(_ requestID: String, audioURL: URL, code: String, message: String) -> Bool {
        do {
            guard try coordinator.saveForRetry(requestID: requestID, audioURL: audioURL, source: .iPhoneNote,
                                               code: code, message: message) != nil else { return false }
            messages.showProblem(message, recordingID: requestID)
            reloadHistory()
        } catch {
            // The file stays on disk, and the recovery sweep adds it to History later.
            messages.showProblem("The recording is on this iPhone but could not be added to History. Check available storage.")
        }
        return true
    }

    private func transcribe(_ requestID: String, audioURL: URL, seconds: Double,
                            streamer: (any RealtimeTranscriptionStreamer)?) {
        noteActivity.stopRecording(transcribing: true)
        updateLiveActivity(phase: "processing", statusText: "Transcribing…")
        let shownActivity = liveActivity?.id
        Task {
            let result = await finishInBackground(requestID) { [coordinator] in
                try await coordinator.processRecording(
                    requestID: requestID, audioURL: audioURL, source: .iPhoneNote,
                    durationMS: max(200, Int(seconds * 1000)), toneOverrideID: Self.toneID,
                    saveToNotes: true, activeStreamer: streamer
                )
            }
            var tryAgain = true
            switch result {
            case .success: break
            case .failure(is CancellationError): break // Kept for Retry, which starts below.
            case .failure(let error):
                messages.showProblem(error.localizedDescription, recordingID: requestID)
                tryAgain = false
            }
            reloadHistory()
            noteActivity.finishTranscribing(requestID)
            // A newer note may be on the Lock Screen by now.
            if liveActivity?.id == shownActivity { endLiveActivity() }
            if tryAgain { await retryOfflinePending() }
        }
    }

    /// Keeps processing after the person leaves the app. If iOS runs out of patience first, the
    /// recording becomes retryable instead of staying "transcribing".
    private func finishInBackground(
        _ requestID: String, _ operation: @escaping @Sendable () async throws -> DictationPipelineResult
    ) async -> Result<DictationPipelineResult, any Error> {
        let work = Task { try await operation() }
        let background = BackgroundTime("Finish dictation") { [coordinator] in
            coordinator.interrupt(requestID: requestID)
            work.cancel()
        }
        defer { background.end() }
        return await work.result
    }

    private func startMeter() {
        var stall = CaptureStall(now: ProcessInfo.processInfo.systemUptime)
        meter = Task { [weak self] in
            while true {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self else { return }
                recordedSeconds = recorder.capturedSeconds
                if recordedSeconds >= RecordingPolicy.maxSeconds {
                    finishRecording(.limit)
                } else if stall.isStalled(captured: recordedSeconds, now: ProcessInfo.processInfo.systemUptime) {
                    finishRecording(.inputLost)
                }
            }
        }
    }

    // MARK: - Sync & Keychain Actions

    func applyQRCode(_ qrString: String) throws {
        let payload = try QRProvisioningPayload.decode(from: qrString)
        try vault.updateConfig { $0 = payload.applying(to: $0) }
        reloadAll()
        messages.showNotice(Self.setupMessage)
        Task { await syncNow() }
    }

    /// Changes stored settings. Returns the reason when nothing was saved.
    func updateConfig(_ change: (inout CloudConfig) -> Void) -> String? {
        do {
            config = try vault.updateConfig(change)
            keysUnavailable = false
            return nil
        } catch {
            keysUnavailable = vault.isUnavailable
            return error.localizedDescription
        }
    }

    func syncNow() async {
        guard !isSyncing, config.hasSyncConfig else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            _ = try await coordinator.sync.syncNow(database: database, config: config)
            syncFinished(error: nil)
        } catch {
            syncFinished(error: error.localizedDescription)
        }
    }

    private func syncFinished(error: String?) {
        syncError = error
        messages.clearNotice(Self.setupMessage)
        if error == nil { reloadAll() }
    }

    /// Returns the reason when the recording still could not be transcribed.
    func retryRecording(id: String) async -> String? {
        let result = await finishInBackground(id) { [coordinator] in try await coordinator.retryFailedItem(id: id) }
        reloadHistory()
        switch result {
        case .success:
            messages.retried(id, stillFailing: nil)
            return nil
        case .failure(is CancellationError):
            return "Personal Flow closed before this finished. The recording is saved. Try again."
        case .failure(let error):
            return error.localizedDescription
        }
    }

    func retryOfflinePending() async {
        guard !retryingOffline, activity == .idle else { return }
        retryingOffline = true
        defer { retryingOffline = false }
        let failed = coordinator.automaticRetryItems()
        for item in failed {
            _ = await finishInBackground(item.id) { [coordinator] in try await coordinator.retryFailedItem(id: item.id) }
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

    var recoveryItems: [HistoryItem] {
        history.filter(PhoneHistoryPresentation.needsRecovery)
    }

    func saveEditedNote(_ text: String) -> Bool {
        let draft = NoteDraft(body: text)
        guard draft.canSave else { return false }
        do {
            try database.upsertNote(draft.applied(to: QuickNote(title: "", body: "")))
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
        if !saveSnippet(removed) { messages.showProblem("The snippet couldn’t be removed. Try again.") }
    }

    /// Plays or stops a saved recording. Returns the reason when it cannot play.
    func togglePlayback(for item: HistoryItem) -> String? {
        if playingHistoryID == item.id {
            stopPlayback()
            return nil
        }
        guard !meetingCaptureActive, !checkingMicrophone, !startingRecording, activity != .recording else {
            return "Finish recording first."
        }
        stopPlayback()
        guard let name = item.audioRelPath,
              case let url = database.recordingsDirectory.appendingPathComponent(name),
              FileManager.default.fileExists(atPath: url.path) else {
            return "This recording is no longer on this iPhone. Audio is kept for 14 days."
        }
        do {
            // The default category follows the Silent switch, so Play could be mute.
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback)
            try session.setActive(true)
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            guard player.play() else { throw CocoaError(.fileReadCorruptFile) }
            audioPlayer = player
            playingHistoryID = item.id
            return nil
        } catch {
            stopPlayback()
            return "This recording couldn’t be played."
        }
    }

    private func stopPlayback() {
        guard let player = audioPlayer else { return }
        player.stop()
        audioPlayer = nil
        playingHistoryID = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    nonisolated public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finished = ObjectIdentifier(player)
        Task { @MainActor in
            if audioPlayer.map(ObjectIdentifier.init) == finished { stopPlayback() }
        }
    }

    // MARK: - Live Activity

    private func activityContent(phase: String, statusText: String, startedAt: Date) -> ActivityContent<FlowActivityAttributes.ContentState> {
        let end = startedAt.addingTimeInterval(RecordingPolicy.maxSeconds)
        let tone = tones.first { $0.id == Self.toneID }?.name ?? "Smart Auto"
        return ActivityContent(
            state: .init(phase: phase, statusText: statusText, toneName: tone, expiresAt: end),
            staleDate: end
        )
    }

    private func startLiveActivity() {
        endLiveActivity() // An earlier note that is still being transcribed. Its Stop link would end this one.
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let startedAt = Date()
        // Non-fatal on simulator or if the person turned Live Activities off.
        liveActivity = try? Activity.request(
            attributes: FlowActivityAttributes(startedAt: startedAt),
            content: activityContent(phase: "recording", statusText: "Recording note", startedAt: startedAt),
            pushType: nil
        )
    }

    private func updateLiveActivity(phase: String, statusText: String) {
        guard let liveActivity else { return }
        let id = liveActivity.id
        let content = activityContent(phase: phase, statusText: statusText, startedAt: liveActivity.attributes.startedAt)
        Task { await Self.updateActivity(id: id, content: content) }
    }

    private func endLiveActivity() {
        guard let id = liveActivity?.id else { return }
        liveActivity = nil
        Task { await Self.endActivities([id]) }
    }

    private nonisolated static func updateActivity(id: String, content: ActivityContent<FlowActivityAttributes.ContentState>) async {
        if let act = Activity<FlowActivityAttributes>.activities.first(where: { $0.id == id }) {
            await act.update(content)
        }
    }

    private nonisolated static func endActivities(_ ids: [String]) async {
        for act in Activity<FlowActivityAttributes>.activities where ids.contains(act.id) {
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

/// What Quick Notes are doing. Only recording needs the microphone, so a new note can start while
/// earlier ones are transcribed.
struct NoteActivity: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case idle, recording, processing
    }

    /// The note being recorded now.
    private(set) var recording: String?
    private var transcribing: Set<String> = []

    var state: State { recording != nil ? .recording : transcribing.isEmpty ? .idle : .processing }
    var canRecord: Bool { recording == nil }

    mutating func startRecording(_ id: String) { recording = id }

    mutating func stopRecording(transcribing continues: Bool) {
        if continues, let recording { transcribing.insert(recording) }
        recording = nil
    }

    mutating func finishTranscribing(_ id: String) { transcribing.remove(id) }

    /// Why a new note cannot start, so a request is never ignored without a word.
    static func refusal(meeting: Bool, microphoneCheck: Bool) -> String? {
        if meeting { return "No note was recorded. Finish the meeting recording first." }
        if microphoneCheck { return "No note was recorded. Finish the microphone check first." }
        return nil
    }
}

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
