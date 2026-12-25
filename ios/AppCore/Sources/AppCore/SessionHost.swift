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
public final class SessionHost: NSObject, AVAudioPlayerDelegate, RecordActions {

    // MARK: - Observable State

    private(set) var appGroup: AppGroup.Probe
    private(set) var microphone: AVAudioApplication.recordPermission
    private var noteActivity = NoteActivity()
    private let sounds = InteractionSounds()
    var activity: NoteActivity.State { noteActivity.state }
    /// A keyboard's dictation is being recorded while the person uses other apps.
    var isDictating: Bool { noteActivity.isDictation }
    private(set) var recordedSeconds: Double = 0
    /// How long a keyboard has been recording that no keyboard shows. The recording bar shows it with Stop.
    private(set) var keyboardSeconds: Double?
    /// The keyboard's recording that was stopped here, until the app has sent it.
    @ObservationIgnored private var stoppedKeyboardID: String?
    /// What the recording bar says.
    private(set) var messages = RecordingMessages()

    private(set) var vocabulary: [VocabEntry] = []
    private(set) var snippets: [SnippetEntry] = []
    private(set) var tones: [ToneProfile] = []
    /// The style picked for one Quick Note. The next one uses the default again.
    private var pickedStyleID: String?
    private(set) var defaultStyleID = ToneProfile.automaticID
    private(set) var keyboardStyleID = ToneProfile.automaticID
    private let noteTargets = NoteTargets()
    private(set) var config = CloudConfig()
    /// The Keychain refused a read. The keys still exist, so nothing should ask for new ones.
    private(set) var keysUnavailable = false
    private(set) var lastSyncAt: String = "Never"
    private(set) var isSyncing = false
    private(set) var syncError: String?
    private(set) var profileExpiresAt: Date?
    public private(set) var playingHistoryID: String?
    private(set) var selectedTab: AppTab = .today
    /// A page of the side menu, over the place it was opened from. `personalflow://settings` (the keyboard's gear key) sets it.
    private(set) var sidePage: SidePage?
    var showsSideMenu = false
    /// Meetings: it lives as long as the app, so a recording outlives the page it was started on.
    @ObservationIgnored private(set) lazy var notetaker = NotetakerModel(host: self)
    /// The open page in Settings.
    var settingsPage: SettingsPage?

    // MARK: - Collaborators

    let vault = KeychainVault()
    let database: FlowDatabase
    let coordinator: DictationCoordinator
    private let continuous: ContinuousDictationStore
    let records: RecordsModel
    let insights: InsightsModel
    private let recorder = DictationRecorder()
    private let pathMonitor = NWPathMonitor()
    private var liveActivity: Activity<FlowActivityAttributes>?
    private var audioPlayer: AVAudioPlayer?
    private var meter: Task<Void, Never>?
    private var retentionWork: Task<Void, Never>?
    private var activeStreamer: (any RealtimeTranscriptionStreamer)?
    private(set) var meetingCaptureActive = false
    private var startingRecording = false
    /// True while a continuous dictation plays its start sound. A second press of the control sets it back, and nothing starts.
    private var startingDictation = false
    /// Plays the stop sound for a keyboard's recording that was stopped here.
    private var keyboardStops: Task<Void, Never>?
    private var checkingMicrophone = false
    private var retryingOffline = false
    private var syncTime: BackgroundTime?

    private static let setupMessage = "Set up from Mac. Syncing your library…"
    private static let dictatingText = "Listening"
    private static let needsLiveActivity = "Continuous dictation needs Live Activities, to show that the microphone is on. Turn them on for Personal Flow in the iPhone’s Settings."
    static let microphoneOff = "Personal Flow can’t use the microphone. Allow it in iPhone Settings."

    public static func open() throws -> SessionHost {
        try SessionHost(database: FlowDatabase.defaultDatabase())
    }

    private init(database db: FlowDatabase) {
        self.database = db
        self.coordinator = DictationCoordinator(database: db, vault: vault)
        self.continuous = ContinuousDictationStore(database: db)
        self.records = RecordsModel(coordinator: coordinator, archive: .local())
        self.insights = InsightsModel(database: db)
        self.appGroup = AppGroup.probe()
        self.microphone = DictationRecorder.microphoneStatus()
        super.init()
        sounds.load(from: db)
        records.actions = self
        records.enter(.dictations)
        records.cleaner = { text, protected in
            await Task.detached(priority: .userInitiated) { KeyboardCleanup.clean(text, protected: protected) }.value
        }
        records.canFinishDelete = { [weak self] in self?.activity ?? .idle == .idle }
        records.onChange = { [weak self] in
            self?.reloadLibrary()
            self?.coordinator.triggerBackgroundSync()
        }

        // Nothing records yet, so a dictation that still says it does was cut off when the app closed.
        coordinator.rescueContinuousDictation(in: continuous, appStarted: true)
        coordinator.sweepIfDue()
        reloadAll()
        retentionWork = coordinator.sweepDaily { [weak self] in self?.activity == .idle }

        DictateControl.press = { [weak self] in try await self?.pressDictateControl() }
        NotificationCenter.default.addObserver(forName: .personalFlowStartQuickNote, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.startQuickNote() }
        }
        NotificationCenter.default.addObserver(forName: .personalFlowStopRecording, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handle(.stopLink) }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            // The app ends when this returns, so nothing here may wait for later.
            MainActor.assumeIsolated { self?.closeDictationBeforeExit() }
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
        NotificationCenter.default.addObserver(forName: DictationCoordinator.syncsDidEnd, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.coordinator.isSyncing else { return }
                self.syncTime?.end()
                self.syncTime = nil
            }
        }
        coordinator.syncIfStale()
    }

    private func reloadHistory() { records.reload() }

    // MARK: - Places

    func go(to place: AppPlace) {
        showsSideMenu = false
        notetaker.leave()
        switch place {
        case .tab(let tab, let fromTop):
            sidePage = nil
            selectedTab = tab
            guard let kind = tab.records else { return }
            records.enter(kind)
            if fromTop { records.show(kind) }
        case .side(let page):
            UIApplication.endTyping() // The place stays under the page, and would keep the keyboard.
            settingsPage = nil
            sidePage = page
        }
    }

    func openSettings(_ page: SettingsPage) {
        go(to: .side(.settings))
        settingsPage = page
    }

    func closeSidePage() { sidePage = nil }

    /// Goes where an opened record lives. In My Voice nothing opens one, so there it only changed by itself.
    func follow(_ opened: FlowRecord.ID?) {
        guard let opened, selectedTab.records != nil, selectedTab != AppTab(opened) else { return }
        go(to: .tab(AppTab(opened)))
    }

    /// Opens a record found somewhere else, in the place where its kind lives.
    func open(_ record: FlowRecord) {
        go(to: .tab(AppTab(record.id)))
        records.open(record.id)
    }

    func showAttention() {
        go(to: .tab(.today))
        records.showAttention(in: .dictations)
    }

    public func copyText(_ text: String) { UIPasteboard.general.string = text }

    func reloadAll() {
        reloadHistory()
        config = vault.loadConfig()
        // A failed read stays cached. iPhone never prompts for the Keychain, so asking again is safe.
        if vault.isUnavailable, let stored = try? vault.loadConfigOrThrow() { config = stored }
        keysUnavailable = vault.isUnavailable
        reloadLibrary()
        lastSyncAt = database.getSetting("last_sync_at") ?? "Never"
        profileExpiresAt = Self.installedProfileExpiry
            ?? database.getSetting("iphone_profile_expires_at").flatMap { ISO8601DateFormatter().date(from: $0) }
    }

    /// Runs each time the person returns to the app.
    func becameActive() {
        // Rows left unfinished by an earlier launch. The 15 minute grace protects a dictation the
        // keyboard may be running right now.
        if activity == .idle {
            coordinator.rescueContinuousDictation(in: continuous)
            try? database.recoverInterruptedRecordings()
            coordinator.sweepIfDue()
        }
        reloadAll()
        coordinator.syncIfStale()
        Task { await retryOfflinePending() }
    }

    /// Saves what is open and carries out a waiting delete. The sync that follows gets the time to reach the
    /// other device.
    func wentToBackground() {
        records.saveEverything()
        syncInBackground()
    }

    private func syncInBackground() {
        coordinator.sendWaitingSync()
        guard coordinator.isSyncing, syncTime == nil else { return }
        syncTime = BackgroundTime("Finish sync") { [weak self] in
            self?.coordinator.syncWasCutOff()
            self?.syncTime = nil
        }
    }

    // Signing changes replace the app bundle. Read it once for this process.
    private static let installedProfileExpiry = embeddedProfileExpiry()

    func requestMicrophone() async {
        _ = await DictationRecorder.requestMicrophone()
        microphone = DictationRecorder.microphoneStatus()
    }

    public func handleIncomingURL(_ url: URL) {
        guard url.scheme == KeyboardAppRoute.scheme else { return }
        if let place = AppPlace(name: url.host ?? "") {
            return go(to: place)
        }
        switch url.host {
        case "stop-flow":
            handle(.stopLink)
        case "quick-note":
            Task { await startQuickNote() }
        case KeyboardAppRoute.dictate.rawValue:
            Task { await startContinuousDictation() }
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
        switch await retryRecording(id: id) {
        case .done(let notice): if let notice { messages.showNotice(notice, recordingID: id) }
        case .failed(let reason): messages.retried(id, stillFailing: reason)
        }
    }

    // MARK: - Quick Note recording

    /// `note` gets the words when they are ready. Without one they become a note of their own.
    func startQuickNote(into note: String? = nil) async {
        notetaker.makeRoom() // Also for the reason why no note can start.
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
        await sounds.beforeStart()
        guard !meetingCaptureActive, !checkingMicrophone, noteActivity.canRecord else { return }
        stopPlayback()
        beginRecording(into: note)
    }

    func finishQuickNote() { finishRecording(.asked) }

    func cancelQuickNote() {
        guard let requestID = noteActivity.recording else { return }
        if isDictating { return cancelDictation() }
        defer { pickedStyleID = nil }
        endCapture()?.cancel()
        switch RecordingPolicy.cancel(recorder.finish(), requestID: requestID, coordinator: coordinator, styleID: pickedStyle?.id) {
        case .dropped: break
        case .kept:
            messages.showNotice(RecordingMessages.cancelled, recordingID: requestID)
            reloadHistory()
        case .unsaved:
            messages.showProblem("Cancelled. The recording is saved but could not be added to Today yet.")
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

    private func beginRecording(into note: String?) {
        let requestID = UUID().uuidString.lowercased()
        // An existing note has no line about left-out words and no way to bring them back.
        let streamer = coordinator.startStreamingSession(keepsEveryVoice: note != nil)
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
        if let note { noteTargets.set(note, for: requestID) { database.historyItem(id: $0) != nil } }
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
        if isDictating { return finishDictation(reason) }
        defer { pickedStyleID = nil }
        let streamer = endCapture()
        let captured = recorder.finish()
        let audioURL = recordingURL(requestID)

        let kept: Bool
        switch RecordingPolicy.outcome(of: captured) {
        case .transcribe:
            sounds.afterStop(asked: reason == .asked, kept: true)
            if let notice = reason.notice { messages.showNotice(notice, recordingID: requestID) }
            transcribe(requestID, audioURL: audioURL, seconds: captured?.seconds ?? 0, streamer: streamer, endedBecause: reason.notice)
            return
        case .keepForRetry(let code, let message):
            kept = keepForRetry(requestID, audioURL: audioURL, code: code, message: message)
        case .discard:
            kept = false
        }
        sounds.afterStop(asked: reason == .asked, kept: kept)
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
                                               code: code, message: message, styleID: pickedStyle?.id) != nil else { return false }
            messages.showProblem(message, recordingID: requestID)
            reloadHistory()
        } catch {
            // The file stays on disk, and the recovery sweep adds it to History later.
            messages.showProblem("The recording is on this iPhone but could not be added to Today. Check available storage.")
        }
        return true
    }

    private func transcribe(_ requestID: String, audioURL: URL, seconds: Double,
                            streamer: (any RealtimeTranscriptionStreamer)?, endedBecause: String?) {
        noteActivity.stopRecording(transcribing: true)
        let styleID = pickedStyle?.id, isNewNote = noteTargets.note(for: requestID) == nil
        updateLiveActivity(phase: "processing", statusText: "Transcribing…")
        let shownActivity = liveActivity?.id
        Task {
            let result = await finishInBackground(requestID) { [coordinator] in
                try await coordinator.processRecording(
                    requestID: requestID, audioURL: audioURL, source: .iPhoneNote,
                    durationMS: max(200, Int(seconds * 1000)), toneOverrideID: styleID,
                    saveToNotes: isNewNote, activeStreamer: streamer
                )
            }
            var tryAgain = true
            switch result {
            case .success(let done):
                if let notice = coordinator.notice(for: done) { messages.showNotice(notice, after: endedBecause, recordingID: requestID) }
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
        let result = await work.result
        if case .success(let done) = result { deliver(done, requestID) }
        // It ended after the person left, so nothing else will send it before they return.
        if UIApplication.shared.applicationState == .background { syncInBackground() }
        return result
    }

    /// Adds the words to the note they were spoken for, at the first try or a later one.
    private func deliver(_ done: DictationPipelineResult, _ requestID: String) {
        guard let note = noteTargets.take(requestID), !done.text.isEmpty else { return }
        switch records.append(done.text, toNote: note) {
        case .added: break
        case .newNote: messages.showNotice("The note was no longer there, so your words are in a new one.", recordingID: requestID)
        case .failed: messages.showNotice("The note could not be saved. Your words are in Today.", recordingID: requestID)
        }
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

    // MARK: - Continuous dictation

    var hiddenSound: [HiddenSound] { continuous.hiddenSound }

    /// Starts the dictation a keyboard asked for, because it got no sound itself. The link opened this app.
    private func startContinuousDictation() async {
        // Without a fresh request this is a link from somewhere else, or the same link again.
        guard let request = continuous.takeRequest() else { return }
        try? await record(request, inFront: true)
    }

    /// The Dictate control in Control Center, on the Lock Screen or on the Action Button. The app stays in the
    /// background. The first press starts a dictation, the next one stops and saves it.
    private func pressDictateControl() async throws {
        if startingDictation {
            startingDictation = false
            return
        }
        if stopContinuousDictation() {
            await keyboardStops?.value // iOS may stop the app as soon as this returns.
            return
        }
        guard try continuous.request() != nil, let request = continuous.takeRequest() else { return }
        try await record(request, inFront: false)
    }

    /// Stops the one that is running, in the app or in a keyboard, and saves it in Today. False when there was none.
    @discardableResult
    func stopContinuousDictation() -> Bool {
        if isDictating {
            finishRecording(.asked)
            return true
        }
        guard let stopped = coordinator.stopContinuousDictation(in: continuous) else { return false }
        if stopped.isOurs {
            stoppedKeyboardID = stopped.id
            keyboardStops = Task { await soundWhenKeyboardStops(stopped.id) }
        }
        return true
    }

    /// The keyboard closes the microphone and saves, usually within a second. Later than that a sound would only puzzle.
    private func soundWhenKeyboardStops(_ id: String) async {
        for _ in 0..<20 {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            if let current = continuous.current, current.id == id, current.isLive { continue }
            guard noteActivity.canRecord else { return } // A new recording would have the sound in it.
            let saved = database.historyItem(id: id)
            return sounds.afterStop(asked: true, kept: saved != nil && saved?.state != .cancelled)
        }
    }

    /// Returns the reason when it was not saved. Switching it off also ends a dictation that is running.
    func setContinuousDictation(_ enabled: Bool) -> String? {
        do { try database.setSettings([ContinuousDictation.enabledSetting: enabled ? "true" : "false"]) } catch {
            return "Continuous dictation could not be changed. Try again."
        }
        if !enabled { stopContinuousDictation() }
        return nil
    }

    func setInteractionSounds(_ isOn: Bool) throws {
        try database.setInteractionSounds(isOn)
        sounds.load(from: database)
    }

    /// Looks for a keyboard's recording while the app is on screen, because the orange dot alone cannot be tapped.
    func followKeyboard() async {
        defer { keyboardSeconds = nil }
        var followed: String?
        while !Task.isCancelled {
            if !isDictating { coordinator.rescueContinuousDictation(in: continuous) }
            let live = continuous.current.flatMap { $0.isLive && $0.byKeyboard ? $0 : nil }
            let seconds = live.flatMap { $0.isAway ? $0.seconds.rounded(.down) : nil }
            if seconds != keyboardSeconds { keyboardSeconds = seconds }
            if let followed, live?.id != followed { reloadHistory() }
            // After Stop no keyboard turns it into words, so the app does, once it is saved and nothing else is being
            // sent. Only that one: a keyboard may be sending another right now.
            if let stopped = stoppedKeyboardID, live?.id != stopped, !retryingOffline, activity == .idle {
                Task { await retryOfflinePending(only: stopped) }
            }
            followed = live?.id
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
        }
    }

    private func record(_ request: ContinuousDictation, inFront: Bool) async throws {
        func refuse(_ reason: String) -> DictateControl.Refusal {
            continuous.refuse(request)
            messages.showProblem(reason)
            return .init(reason)
        }
        guard database.getSettingBool(ContinuousDictation.enabledSetting, default: false) else {
            throw refuse("Continuous dictation is off. Turn it on in Personal Flow’s Settings.")
        }
        // In another app the Live Activity is the sign that the microphone is on, and the way to stop it.
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { throw refuse(Self.needsLiveActivity) }
        if meetingCaptureActive || checkingMicrophone || startingRecording || !noteActivity.canRecord {
            throw refuse("The microphone is in use. Finish that first, then dictate again.")
        }
        startingRecording = true
        defer { startingRecording = false }
        messages.clear()
        if microphone != .granted, inFront { await requestMicrophone() }
        guard microphone == .granted else { throw refuse(Self.microphoneOff) }
        if inFront, await !isInFront() { throw refuse("The microphone could not start. Try again.") }
        startingDictation = true
        await sounds.beforeStart()
        guard startingDictation else { return }
        startingDictation = false
        guard !meetingCaptureActive, !checkingMicrophone, noteActivity.canRecord else {
            throw refuse("The microphone could not start. Try again.")
        }
        stopPlayback()
        recordedSeconds = 0
        noteActivity.startRecording(request.id, isDictation: true)
        // The sign comes first. iOS wants one for a recording that starts in the background.
        startLiveActivity()
        do {
            guard liveActivity != nil else { throw refuse(Self.needsLiveActivity) }
            do {
                try recorder.start(to: recordingURL(request.id), use: .note)
                try continuous.begin(request)
            } catch {
                recorder.cancel()
                throw refuse("The microphone could not start. Close other apps that use it, then try again.")
            }
        } catch {
            noteActivity.stopRecording(transcribing: false)
            endLiveActivity()
            throw error
        }
        followDictation(request)
    }

    /// The link can arrive while iOS is still bringing the app to the front.
    private func isInFront() async -> Bool {
        for _ in 0..<60 {
            if UIApplication.shared.applicationState == .active { return true }
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return false }
        }
        return false
    }

    /// Tells the keyboards how it goes, and does what one of them asks.
    private func followDictation(_ request: ContinuousDictation) {
        let id = request.id
        var watch = DictationWatch(now: ProcessInfo.processInfo.systemUptime)
        meter = Task { [weak self] in
            while true {
                do { try await Task.sleep(for: .milliseconds(125)) } catch { return }
                guard let self else { return }
                let seconds = recorder.capturedSeconds
                if Int(seconds) != Int(recordedSeconds) { recordedSeconds = seconds }
                let level = recorder.takeLevel()
                let step = watch.step(seconds: seconds, now: ProcessInfo.processInfo.systemUptime) {
                    try self.continuous.report(id, level: level, seconds: seconds)
                }
                switch step {
                case .goOn: break
                case .showSign(let endsSoon, let warns):
                    updateLiveActivity(phase: "recording", statusText: endsSoon ? ContinuousDictation.endsSoon(byKeyboard: false) : Self.dictatingText,
                                       alert: warns)
                case .finish(let reason, let asked): return finishDictation(reason, askedByKeyboard: asked)
                case .cancel: return cancelDictation()
                }
            }
        }
    }

    private func finishDictation(_ reason: RecordingPolicy.EndReason, askedByKeyboard: Bool = false) {
        guard isDictating, let id = noteActivity.recording else { return }
        _ = endCapture()
        let saved = RecordingPolicy.close(recorder.finish(), dictation: id, styleID: continuous.current?.styleID, reason: reason,
                                          askedByKeyboard: askedByKeyboard, coordinator: coordinator, store: continuous)
        noteActivity.stopRecording(transcribing: false)
        endLiveActivity()
        reloadHistory()
        guard !askedByKeyboard else { return } // That keyboard plays the sound, transcribes it and types the words.
        sounds.afterStop(asked: reason == .asked, kept: saved)
        if saved, let ending = reason.ending(askedByKeyboard: false) {
            messages.showNotice(ending.message(saved: true), recordingID: id)
        }
        Task { await retryOfflinePending() }
    }

    private func cancelDictation() {
        guard isDictating, let id = noteActivity.recording else { return }
        _ = endCapture()
        let result = RecordingPolicy.cancel(recorder.finish(), requestID: id, coordinator: coordinator,
                                            source: .iPhoneKeyboard, styleID: continuous.current?.styleID)
        continuous.drop(id)
        if result == .kept { messages.showNotice(RecordingMessages.cancelled, recordingID: id) }
        noteActivity.stopRecording(transcribing: false)
        endLiveActivity()
        reloadHistory()
    }

    private func closeDictationBeforeExit() {
        guard isDictating, let id = noteActivity.recording else { return }
        _ = endCapture()
        RecordingPolicy.close(recorder.finish(), dictation: id, styleID: continuous.current?.styleID, reason: .appClosed,
                              askedByKeyboard: false, coordinator: coordinator, store: continuous)
        noteActivity.stopRecording(transcribing: false)
        guard let activity = liveActivity?.id else { return }
        // A sign that says "Listening" must not outlive the microphone.
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            await Self.endActivities([activity])
            done.signal()
        }
        _ = done.wait(timeout: .now() + 1)
    }

    #if DEBUG
    /// The page of Continuous dictation for a screenshot, without a microphone.
    func pretendDictation(seconds: Double) {
        recordedSeconds = seconds
        noteActivity.startRecording("sample", isDictation: true)
    }
    #endif

    // MARK: - Sync & Keychain Actions

    /// Somebody in the family uses this iPhone, or will: it has no provider keys and no sync.
    var isFamilyPhone: Bool { config.profile == .family || !AppIdentity.current.isOwners }

    /// Sets this iPhone up from a scanned code. Its history, words, styles and settings stay as they are.
    func applyQRCode(_ code: String) async throws {
        switch try PhoneSetup.read(code, on: vault.loadConfigOrThrow()) {
        case .owner(let payload):
            try vault.updateConfig { $0 = payload.applying(to: $0) }
            reloadAll()
            messages.showNotice(Self.setupMessage)
            Task { await syncNow() }
        case .family(let invitation):
            let connection = try await invitation.pair()
            try vault.updateConfig { if $0.profile != .owner { $0.use(family: connection) } }
            reloadAll()
            messages.showNotice("Connected. Dictation is ready.")
        }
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
        guard error == nil else { return }
        reloadAll()
        // A recording found without its record waited for this.
        Task { await retryOfflinePending() }
    }

    public func retryRecording(id: String) async -> RetryResult {
        messages.retrying(id)
        let isNewNote = noteTargets.note(for: id) == nil
        let result = await finishInBackground(id) { [coordinator] in try await coordinator.retryFailedItem(id: id, savesNote: isNewNote) }
        reloadHistory()
        switch result {
        case .success(let done):
            messages.retried(id, stillFailing: nil)
            return .done(notice: coordinator.notice(for: done))
        case .failure(is CancellationError):
            return .failed("Personal Flow closed before this finished. The recording is saved. Try again.")
        case .failure(let error):
            return .failed(error.localizedDescription)
        }
    }

    func retryOfflinePending(only id: String? = nil) async {
        guard !retryingOffline, activity == .idle else { return }
        retryingOffline = true
        if let id, id == stoppedKeyboardID { stoppedKeyboardID = nil } // Not before: a note may have started since.
        defer { retryingOffline = false }
        let failed = coordinator.automaticRetryItems(only: id)
        // One may have been cancelled in the keyboard while the ones before it were sent.
        for item in failed where database.historyItem(id: item.id)?.state == .failedRetryable {
            let isNewNote = noteTargets.note(for: item.id) == nil
            let result = await finishInBackground(item.id) { [coordinator] in
                try await coordinator.retryFailedItem(id: item.id, savesNote: isNewNote)
            }
            // Only that a style was not used. News that is told once waits for a dictation the person is looking at.
            if case .success(let done) = result, let notice = done.styleNotice { messages.showNotice(notice, recordingID: item.id) }
        }
        if !failed.isEmpty { reloadHistory() }
    }

    func reloadLibrary() {
        vocabulary = database.listVocabulary()
        snippets = database.listSnippets()
        tones = database.listTones()
        defaultStyleID = database.defaultStyleID(for: .notes)
        keyboardStyleID = database.defaultStyleID(for: .keyboard)
    }

    // MARK: - Styles

    var shownStyles: [ToneProfile] { tones.filter { !records.isLeaving($0) } }
    /// `nil` also when the picked style was deleted or kept for selected text since.
    private var pickedStyle: ToneProfile? { shownStyles.first { $0.id == pickedStyleID && $0.isForSpeaking } }
    /// What the next Quick Note is written in, or the one being recorded.
    var noteStyle: ToneProfile {
        pickedStyle ?? shownStyles.first { $0.id == defaultStyleID } ?? ToneProfile.original(id: ToneProfile.automaticID)!
    }
    var noteStyles: [ToneProfile] { shownStyles.filter { $0.isForSpeaking && ($0.isShownInPickers || $0.id == noteStyle.id) } }
    var noteStyleIsDefault: Bool { noteStyle.id == defaultStyleID }

    func pickNoteStyle(_ id: String) { pickedStyleID = id == defaultStyleID ? nil : id }

    /// Where a style is in use on this iPhone, by its id. Without words it is in use everywhere.
    var stylesInUse: [String: String] {
        keyboardStyleID == defaultStyleID ? [defaultStyleID: ""] : [keyboardStyleID: "Keyboard", defaultStyleID: "Quick Notes"]
    }

    /// From now on the keyboard and Quick Notes both write in this style.
    func useStyle(_ style: ToneProfile) {
        do {
            for place in [StylePlace.keyboard, .notes] { try database.setDefaultStyle(style.id, for: place) }
            pickedStyleID = nil
        } catch { messages.showProblem("This style could not be made the default. Check available storage.") }
        reloadLibrary()
    }

    func alwaysUseNoteStyle() {
        do {
            try database.setDefaultStyle(noteStyle.id, for: .notes)
            defaultStyleID = noteStyle.id
            pickedStyleID = nil
        } catch { messages.showProblem("This style could not be made the default. Check available storage.") }
    }

    func saveStyle(_ draft: StyleDraft, overriding: Bool) -> RecordsModel.SnippetResult {
        defer { reloadLibrary() } // Also after a clash, so the page can show the newer one.
        return records.save(draft, overriding: overriding)
    }

    /// The library without what waits for its delete.
    var shownWords: [VocabEntry] { vocabulary.filter { !records.isLeaving($0) } }
    var shownSnippets: [SnippetEntry] { snippets.filter { !records.isLeaving($0) } }

    func saveLibraryWord(_ word: String, replacing wrong: String) throws {
        records.finishWordDelete()
        try database.saveLibraryWord(word, replacing: wrong)
        reloadLibrary()
        coordinator.triggerBackgroundSync()
    }

    func saveSnippet(_ draft: SnippetDraft, overriding: Bool) -> RecordsModel.SnippetResult {
        defer { reloadLibrary() } // Also after a clash, so the page can show the newer one.
        return records.save(draft, overriding: overriding)
    }

    /// Plays or stops a saved recording. Returns the reason when it cannot play.
    public func togglePlayback(for item: HistoryItem) -> String? {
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
        let end = startedAt.addingTimeInterval(isDictating ? ContinuousDictation.maxSeconds : RecordingPolicy.maxSeconds)
        return ActivityContent(
            state: .init(phase: phase, statusText: statusText, toneName: noteStyle.name, expiresAt: end),
            // A dictation renews its sign while it runs, so a crash does not leave one that says "Listening".
            staleDate: isDictating ? Date(timeIntervalSinceNow: 45) : end
        )
    }

    private func startLiveActivity() {
        endLiveActivity() // An earlier note that is still being transcribed. Its Stop link would end this one.
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let startedAt = Date()
        // Non-fatal on simulator or if the person turned Live Activities off.
        liveActivity = try? Activity.request(
            attributes: FlowActivityAttributes(startedAt: startedAt, isDictation: isDictating),
            content: activityContent(phase: "recording", statusText: isDictating ? Self.dictatingText : "Recording note",
                                     startedAt: startedAt),
            pushType: nil
        )
    }

    /// `alert` opens the Dynamic Island for a moment, for something the person should not miss in another app.
    private func updateLiveActivity(phase: String, statusText: String, alert: Bool = false) {
        guard let liveActivity else { return }
        let id = liveActivity.id
        let content = activityContent(phase: phase, statusText: statusText, startedAt: liveActivity.attributes.startedAt)
        let news = alert ? AlertConfiguration(title: "\(statusText)", body: "Finish in the keyboard.", sound: .default) : nil
        Task { await Self.updateActivity(id: id, content: content, alert: news) }
    }

    private func endLiveActivity() {
        guard let id = liveActivity?.id else { return }
        liveActivity = nil
        // In the background iOS may stop the app right after the microphone. The sign has to go first.
        let time = BackgroundTime("End recording sign") {}
        Task {
            await Self.endActivities([id])
            time.end()
        }
    }

    private nonisolated static func updateActivity(id: String, content: ActivityContent<FlowActivityAttributes.ContentState>,
                                                   alert: AlertConfiguration?) async {
        if let act = Activity<FlowActivityAttributes>.activities.first(where: { $0.id == id }) {
            await act.update(content, alertConfiguration: alert)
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
    /// The recording belongs to a keyboard, and its words go there instead of into a note.
    private(set) var isDictation = false
    private var transcribing: Set<String> = []

    var state: State { recording != nil ? .recording : transcribing.isEmpty ? .idle : .processing }
    var canRecord: Bool { recording == nil }

    mutating func startRecording(_ id: String, isDictation: Bool = false) {
        recording = id
        self.isDictation = isDictation
    }

    mutating func stopRecording(transcribing continues: Bool) {
        if continues, let recording { transcribing.insert(recording) }
        recording = nil
        isDictation = false
    }

    mutating func finishTranscribing(_ id: String) { transcribing.remove(id) }

    /// Why a new note cannot start, so a request is never ignored without a word.
    static func refusal(meeting: Bool, microphoneCheck: Bool) -> String? {
        if meeting { return "No note was recorded. Finish the meeting recording first." }
        if microphoneCheck { return "No note was recorded. Finish the microphone check first." }
        return nil
    }
}
