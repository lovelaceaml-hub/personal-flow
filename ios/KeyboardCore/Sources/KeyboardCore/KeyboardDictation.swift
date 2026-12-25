#if os(iOS)
import Foundation
import UIKit
import Observation
import PersonalFlowContracts

/// Direct in-keyboard dictation: records through `WebMicRecorder` (a hidden WKWebView's
/// getUserMedia, because iOS refuses AVAudioSession in keyboards) and streams straight to
/// Deepgram / OpenAI, then polishes, with no app switching and no always-on microphone.
@MainActor
@Observable
public final class KeyboardDictation {

    enum Phase: Equatable, Sendable {
        case warmIdle
        case recording
        case processing
        case ready(Ready)
        case failed(DictationFailure)

        struct Ready: Equatable, Sendable {
            let text: String
            let rawText: String
            var mayAutoInsert: Bool
            /// Set when Insert found no field to type into, so the tap is never silent.
            var insertFailed = false
            /// Why the style was not used and the spoken words were kept.
            var styleNotice: String?
        }
        var isBusy: Bool {
            switch self {
            case .recording, .processing: return true
            default: return false
            }
        }
    }

    enum Blocker: Equatable, Sendable {
        case fullAccessOff
        case appGroupUnavailable
        case notProvisioned

        var message: String {
            switch self {
            case .fullAccessOff:
                return "Turn on Full Access in Settings › Personal Flow"
            case .appGroupUnavailable:
                return "Shared storage unavailable"
            case .notProvisioned:
                return "Tap the three lines, then Open App to finish setup."
            }
        }
    }

    private(set) var hostRevision = 0
    public func hostFieldDidChange() {
        if appLaunch.hint != nil { appLaunch.reset() }
        place.hostChanged(to: target?.document)
        hostRevision &+= 1
    }

    private(set) var phase: Phase = .warmIdle
    private(set) var blocker: Blocker?
    /// The style every dictation starts with.
    private(set) var defaultStyleID = ToneProfile.automaticID
    /// A style picked for the dictation in progress only.
    private var pickedStyleID: String?
    var styleID: String { pickedStyleID ?? defaultStyleID }
    /// Read when the keyboard opens, not on every frame of a recording.
    private(set) var styles: [ToneProfile] = ToneProfile.builtInDefaults.filter(\.isShownInPickers)
    private(set) var recordedSeconds: Double = 0
    private(set) var inputLevel: Float = 0
    private(set) var isMicrophoneReady = false
    private(set) var microphoneName = ""
    private(set) var partialTranscript: String = ""
    /// Available after capture starts. This reflects route selection, not connection health.
    var showsWordsAfterRecording: Bool { isMicrophoneReady && activeStreamer == nil }
    private(set) var lastInsertedUndoInfo: (insertedText: String, rawText: String, styleNotice: String?)?

    let appLaunch = KeyboardAppLaunch()
    private(set) var hasFullAccess: Bool
    private var appGroupProbe: AppGroup.Probe
    private let credentials: KeychainVault
    private var database: FlowDatabase?
    private var coordinator: DictationCoordinator?
    private var recorder: WebMicRecorder
    /// Where the hidden web view lives.
    private weak var micHost: UIView?
    /// Processing that has not produced a result by this point is failed, so the keyboard can never wedge.
    static let processingDeadline: Duration = .seconds(120)

    private var activeRequestID: String?
    private var activeStreamer: (any RealtimeTranscriptionStreamer)?
    /// Text around the cursor when dictation started, for recognition and polish.
    private var activeContext: FieldContext?
    private var captureTask: Task<Void, Never>?
    private var captionTask: Task<Void, Never>?
    private var processingTask: Task<Void, Never>?
    private var processingWatchdog: Task<Void, Never>?
    /// The request being processed sends a saved recording again.
    private var isRetry = false
    private var place = DictationPlace()
    /// The Continuous dictation setting: a recording goes on when the keyboard hides.
    private(set) var isContinuous = false
    /// The running dictation this keyboard shows but did not start: the app records it, or a keyboard that has
    /// hidden since. Nil for one of its own.
    private(set) var continuousID: String?
    /// Whether a keyboard records the one that is running, this one or another. The app's own may be longer.
    private var keyboardRecords = true
    /// This keyboard's own recording, once the shared file names it.
    private var registeredID: String?
    private var continuous: ContinuousDictationStore? { database.map(ContinuousDictationStore.init(database:)) }
    private var continuousWatch: Task<Void, Never>?
    private var requestExpiry: Task<Void, Never>?
    private var cancelledOffer: Task<Void, Never>?
    private weak var target: (any KeyboardTextTarget)?

    private(set) var swipeWords: [String] = []
    private(set) var vocabularyIndex = KeyboardPredictions.VocabularyIndex([])
    var protectedWords: Set<String> { vocabularyIndex.keys }
    let adaptation = KeyboardLearning()
    private(set) var personalDecoder: SwipeDecoder?

    enum DictionaryEntry: Equatable, Identifiable {
        case local(String)
        case profile(VocabEntry)

        var id: String {
            switch self {
            case .local(let word): "local:" + word
            case .profile(let entry): "profile:" + entry.id
            }
        }

        var word: String {
            switch self {
            case .local(let word): word
            case .profile(let entry): entry.correct
            }
        }

        var canRemove: Bool {
            switch self {
            case .local: true
            case .profile(let entry):
                entry.wrong.isEmpty && entry.phoneticHint.isEmpty
            }
        }
    }

    private enum DictionaryError: Error {
        case unavailable
        case staleEntry
    }

    private var privateTypingEnabled: Bool {
        UserDefaults.standard.bool(forKey: "privateTyping")
    }

    var canEditDictionary: Bool {
        !privateTypingEnabled && (!hasFullAccess || database != nil)
    }

    private(set) var dictionaryEntries: [DictionaryEntry] = []
    private(set) var dictionaryMigrationPending = false

    func refreshDictionary() {
        if privateTypingEnabled {
            dictionaryEntries = []
        } else if hasFullAccess {
            dictionaryEntries = database?.listVocabulary().map(DictionaryEntry.profile) ?? []
        } else {
            dictionaryEntries = KeyboardDictionary.loadLocal().words.map(DictionaryEntry.local)
        }
    }

    func addDictionaryWord(_ word: String, swipeEnabled: Bool) throws {
        guard canEditDictionary, KeyboardDictionary.canAdd(word) else { throw DictionaryError.unavailable }
        if hasFullAccess {
            guard let database else { throw DictionaryError.unavailable }
            try database.saveLibraryWord(word)
            coordinator?.triggerBackgroundSync()
        } else {
            var local = KeyboardDictionary.loadLocal()
            local.add(word)
            local.saveLocal()
        }
        refreshSwipeWords(enabled: swipeEnabled)
        refreshDictionary()
    }

    func removeDictionaryEntry(_ entry: DictionaryEntry, swipeEnabled: Bool) throws {
        guard canEditDictionary, entry.canRemove else { throw DictionaryError.unavailable }
        defer {
            refreshSwipeWords(enabled: swipeEnabled)
            refreshDictionary()
        }
        switch entry {
        case .local(let word):
            guard !hasFullAccess else { throw DictionaryError.staleEntry }
            var local = KeyboardDictionary.loadLocal()
            local.remove(word)
            local.saveLocal()
        case .profile(let saved):
            guard hasFullAccess, let database else { throw DictionaryError.staleEntry }
            try database.removeLibraryEntry(saved)
            coordinator?.triggerBackgroundSync()
        }
    }

    func refreshSwipeWords(enabled: Bool) {
        var words: [String] = []
        var migrationPending = false
        if !privateTypingEnabled {
            if hasFullAccess {
                if let database {
                    var migrated = false
                    do {
                        try KeyboardDictionary.migrateLocal { word in
                            if try database.migrateLibraryWord(word) { migrated = true }
                        }
                    } catch {
                        migrationPending = true
                    }
                    if migrated { coordinator?.triggerBackgroundSync() }
                    words = database.personalWords(limit: SwipeDecoder.personalWordLimit)
                }
            } else {
                words = KeyboardDictionary.loadLocal().words
            }
        } else {
            dictionaryEntries = []
        }
        dictionaryMigrationPending = migrationPending
        var seen = Set<String>()
        words = words.filter { seen.insert(TypingLexicon.normalized($0)).inserted }
            .prefix(SwipeDecoder.personalWordLimit).map { $0 }
        guard words != swipeWords else {
            if !enabled { personalDecoder = nil }
            else if personalDecoder == nil, !words.isEmpty { personalDecoder = SwipeDecoder(personalWords: words) }
            return
        }
        swipeWords = words
        vocabularyIndex = KeyboardPredictions.VocabularyIndex(words)
        personalDecoder = enabled && !words.isEmpty ? SwipeDecoder(personalWords: words) : nil
    }

    public init(
        hasFullAccess: Bool,
        appGroup: AppGroup.Probe,
        credentials: KeychainVault = KeychainVault(),
        target: any KeyboardTextTarget
    ) {
        self.recorder = WebMicRecorder()
        self.hasFullAccess = hasFullAccess
        self.appGroupProbe = appGroup
        self.credentials = credentials
        self.target = target
        self.database = hasFullAccess && appGroup.isUsable ? (try? FlowDatabase.defaultDatabase()) : nil
        self.coordinator = database.map { DictationCoordinator(database: $0, vault: credentials) }

        loadStyles()
    }

    #if DEBUG
    enum TestAction: Equatable {
        case quickClean, chooseFormat(QuickTextEdit), chooseStyle(String), pickStyle(String), applyPreview, undoMessage, closeEditor
        case learnLocalWords(Bool), typeExample(String), chooseExample(String), showTyping, showPrivacy
        case undo, insert, openEmoji, searchEmoji, selectEmoji, deleteEmoji, closeEmoji
        case typeLove, chooseHeart, typeNext, clearTest, letters, numbers, symbols
        case typeDigits, typeSpace, typePeriod, showSettings, closeSettings, typeThank, chooseYou
        case manualSwipe, acceptFirstSwipe, autoSwipe, correctLastSwipe, typeWorld
        case previousSwipe, learnOn, learnOff, chooseGod, typeTypo, undoCorrection
        case typeSnippet, typeQuickText, undoReplacement
    }
    var testGridSize = CGSize.zero
    var firstEmojiSuggestion: String?
    var emojiPanelReady = false
    var emojiMatchReady = false
    var testAction: TestAction?

    init(testing coordinator: DictationCoordinator, target: any KeyboardTextTarget) {
        self.hasFullAccess = true
        self.appGroupProbe = AppGroup.probe(container: coordinator.database.rootDirectory)
        self.credentials = coordinator.vault
        self.target = target
        self.database = coordinator.database
        self.coordinator = coordinator
        self.recorder = WebMicRecorder()
        self.recorder.syntheticToneHz = 440
        loadStyles()
    }

    /// A tone of 0 Hz is silence, as from a microphone another app holds.
    func testTone(_ hz: Double) { recorder.syntheticToneHz = hz }

    /// Shows a dictation surface with made-up words, without a microphone or a provider.
    func preview(_ phase: Phase, seconds: Double = 0, caption: String = "", style: String? = nil) {
        pickedStyleID = style
        isMicrophoneReady = phase == .recording
        microphoneName = "iPhone Microphone"
        recordedSeconds = seconds
        partialTranscript = caption
        self.phase = phase
    }
    #endif

    /// The keyboard's view hosts the hidden web view that does the capturing.
    public func attachMicHost(_ view: UIView) {
        micHost = view
        attachRecorder()
    }

    /// While a recording from before is live its web view comes here, and a second one would only cost memory.
    private func attachRecorder() {
        guard let micHost else { return }
        (HiddenCapture.live?.recorder ?? recorder).attach(to: micHost)
    }

    /// Speech already heard is kept in History when the keyboard hides, and never inserted. With Continuous
    /// dictation on the recording goes on instead. Processing can finish in the background.
    public func keyboardDidHide() {
        appLaunch.reset()
        clearFailure()
        cancelledOffer?.cancel() // It is in Today. An old message would greet the next app.
        cancelledOffer = nil
        continuousWatch?.cancel()
        continuousWatch = nil
        requestExpiry?.cancel() // The app is opening.
        requestExpiry = nil
        guard phase == .recording else { return }
        if let continuousID {
            continuous?.leave(continuousID)
            HiddenCapture.live?.askForTime()
            // It goes on without this keyboard. The next one shows it.
            stopShowingContinuous()
            return
        }
        if handOver() { return }
        saveUnfinishedCapture()
        cancelDictation()
    }

    /// Lets this keyboard's own recording outlive it. The live words end here, as they belong to this keyboard.
    private func handOver() -> Bool {
        guard !recorder.cannotGoOn, let registeredID, let coordinator,
              HiddenCapture.adopt(recorder, id: registeredID, coordinator: coordinator) else { return false }
        self.registeredID = nil
        let next = WebMicRecorder()
        #if DEBUG
        next.syntheticToneHz = recorder.syntheticToneHz
        #endif
        recorder = next // `cancelDictation` cancels this one, which has nothing.
        cancelDictation()
        return true
    }

    /// Keeps the speech of a capture that cannot finish. Returns its History ID if it was kept.
    @discardableResult
    private func saveUnfinishedCapture() -> String? {
        guard let reqID = activeRequestID, let summary = recorder.finishNow() else { return nil }
        return save(summary, reqID: reqID)
    }

    private func save(_ summary: WebMicRecorder.CaptureSummary, reqID: String) -> String? {
        do {
            if WebMicDecisions.hasSpeech(seconds: summary.seconds, speechSeconds: summary.speechSeconds),
               let saved = try coordinator?.saveForRetry(
                requestID: reqID, audioURL: summary.url, source: .iPhoneKeyboard, code: "interrupted",
                message: "The recording was cut short. Retry to transcribe the saved audio.", styleID: styleID) { return saved.id }
            try? FileManager.default.removeItem(at: summary.url)
        } catch {
            // Leave the file in place. The app recovers recordings that have no History row.
        }
        return nil
    }

    private static func interruptedFailure(savedID: String?) -> DictationFailure {
        DictationFailure(.microphone, savedID == nil ? "The mic was interrupted" : "Mic interrupted. Saved in Today.",
                         retryID: savedID)
    }

    func canAutoInsertNow() -> Bool {
        place.isUnchanged(at: target?.document)
    }

    public func refreshFromHost(hasFullAccess access: Bool? = nil) {
        if let access, access != hasFullAccess {
            hasFullAccess = access
            dictionaryEntries = []
            if !access {
                cancelDictation()
                coordinator = nil
                database = nil
            }
        }
        if hasFullAccess && database == nil {
            appGroupProbe = AppGroup.probe()
            if appGroupProbe.isUsable, let db = try? FlowDatabase.defaultDatabase() {
                database = db
                coordinator = DictationCoordinator(database: db, vault: credentials)
            }
        }
        loadFeedback()
        let swipeEnabled = UserDefaults.standard.object(forKey: "swipeTypingEnabled") as? Bool ?? true
        refreshSwipeWords(enabled: swipeEnabled)
        // The companion app can rotate or remove keys while iOS keeps this extension alive.
        guard hasFullAccess, appGroupProbe.isUsable, database != nil else {
            updateBlocker(provisioned: false)
            isContinuous = false
            return
        }
        loadStyles()
        coordinator?.syncUnsentDictations()
        updateBlocker(provisioned: (try? credentials.loadConfigOrThrow().hasAnyTranscriptionKey) == true)
        isContinuous = database?.getSettingBool(ContinuousDictation.enabledSetting, default: false) == true
        attachRecorder()
        watchContinuous()
    }

    // MARK: - Continuous dictation

    /// Shown where the live words are.
    var continuousWarning: String? {
        guard isContinuous || continuousID != nil, phase == .recording,
              ContinuousDictation.isNearEnd(recordedSeconds, byKeyboard: keyboardRecords) else { return nil }
        // At the end this keyboard types its own recording. One from elsewhere is only saved.
        return ContinuousDictation.endsSoon(byKeyboard: keyboardRecords) + (continuousID == nil ? "." : ". After that it waits in Today.")
    }

    /// Shows how long it has run, and says once that the end is near.
    private func showProgress(level: Float, seconds: Double) {
        let warned = continuousWarning != nil
        inputLevel = level
        recordedSeconds = seconds
        if !warned, let continuousWarning {
            UIAccessibility.post(notification: .announcement, argument: continuousWarning)
        }
    }

    /// Leaves the request the app starts from. The link beside the message then opens the app.
    func requestContinuousDictation() {
        guard isContinuous, blocker == nil, !phase.isBusy, let continuous else { return }
        if case .ready = phase { return }
        coordinator?.rescueContinuousDictation(in: continuous)
        // Nothing here may change the bar above the keys: that would remove the link under the finger, and
        // it would not open.
        guard let request = try? continuous.request() else { return }
        // Still here after this long, so the app did not open. It must not start later by itself.
        requestExpiry?.cancel()
        requestExpiry = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard continuous.current?.id == request.id, continuous.current?.phase == .requested else { return }
            continuous.withdrawRequest(request.id)
            guard let self, !self.phase.isBusy else { return }
            if case .ready = self.phase { return }
            self.phase = .failed(DictationFailure(.microphone, "Personal Flow did not open. Open it from your Home Screen."))
        }
    }

    /// Keeps up with whoever records while the keyboard is on screen.
    private func watchContinuous() {
        updateContinuous()
        continuousWatch?.cancel()
        // With the switch off there is nothing to wait for, except the end of one that is still running.
        guard isContinuous || continuousID != nil else { return }
        continuousWatch = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(self?.continuousID == nil ? 500 : 100)) } catch { return }
                guard !Task.isCancelled, let self else { return }
                self.updateContinuous()
            }
        }
    }

    func updateContinuous() {
        guard let continuous, let coordinator, phase != .processing else { return }
        coordinator.rescueContinuousDictation(in: continuous)
        let current = continuous.current
        if let id = continuousID {
            if let current, current.id == id, current.isLive {
                showProgress(level: current.level, seconds: current.seconds)
                return
            }
            stopShowingContinuous()
        }
        guard !phase.isBusy else { return }
        if case .ready = phase { return }
        if let current, current.phase == .recording {
            clearFailure()
            resetCapturePresentation()
            lastInsertedUndoInfo = nil
            pickedStyleID = current.styleID
            continuousID = current.id
            keyboardRecords = current.byKeyboard
            continuous.watch(current.id)
            inputLevel = current.level
            recordedSeconds = current.seconds
            isMicrophoneReady = true
            phase = .recording
        } else if let news = continuous.takeNews() {
            phase = .failed(Self.failure(news))
        }
    }

    private func stopShowingContinuous() {
        continuousID = nil
        keyboardRecords = true
        resetCapturePresentation()
        phase = .warmIdle
    }

    private static func failure(_ news: ContinuousDictation) -> DictationFailure {
        DictationFailure(.microphone, (news.ending ?? .stopped).message(saved: news.isSaved), retryID: news.isSaved ? news.id : nil)
    }

    /// Finish: whoever records closes the recording, and this keyboard turns it into words for the field it was tapped in.
    private func finishContinuous(_ id: String, context: FieldContext?) {
        guard let continuous, let coordinator else { return }
        let style = pickedStyleID
        guard continuous.finish(id, styleID: style) else {
            updateContinuous() // It has just ended in another way, which is shown instead.
            return
        }
        activeRequestID = id
        place = DictationPlace(target?.document)
        inputLevel = 0
        isMicrophoneReady = false
        phase = .processing
        processingTask?.cancel()
        // Strong: iOS may let this keyboard go now, and only it can turn the recording into words.
        processingTask = Task { @MainActor in
            guard let taken = await Self.collect(id, from: continuous, coordinator) else {
                guard !Task.isCancelled else { return }
                self.continuousID = nil
                self.keyboardRecords = true
                let news = continuous.takeNews()
                self.sounds.afterStop(asked: true, kept: news?.isSaved == true) // Too quiet, for example.
                self.endProcessing(reqID: id, phase: .failed(news.map(Self.failure)
                    ?? DictationFailure(.microphone, "The recording did not answer. Look in Today.")))
                return
            }
            self.continuousID = nil
            self.keyboardRecords = true
            self.recordedSeconds = taken.seconds
            self.sounds.afterStop(asked: true, kept: true)
            await self.deliver(reqID: id, complete: taken.isComplete) {
                try await coordinator.processRecording(
                    requestID: id, audioURL: coordinator.continuousRecording(id), source: .iPhoneKeyboard,
                    durationMS: max(200, Int(taken.seconds * 1000)), context: context,
                    toneOverrideID: style ?? taken.styleID, saveToNotes: false
                )
            }
        }
        startWatchdog(reqID: id)
    }

    /// Waits until the file is closed. Nil when it ended without anything to transcribe, or the recorder is gone.
    private static func collect(_ id: String, from store: ContinuousDictationStore,
                                _ coordinator: DictationCoordinator) async -> ContinuousDictation? {
        for _ in 0..<160 {
            if let taken = store.claim(id) { return taken }
            coordinator.rescueContinuousDictation(in: store)
            guard let current = store.current, current.id == id, current.phase != .ended else { return nil }
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return nil }
        }
        return nil
    }

    private func updateBlocker(provisioned: Bool) {
        if !hasFullAccess {
            blocker = .fullAccessOff
        } else if !appGroupProbe.isUsable || database == nil {
            blocker = .appGroupUnavailable
        } else if !provisioned {
            blocker = .notProvisioned
        } else {
            blocker = nil
        }
    }

    func startDictation(context: FieldContext? = nil) {
        guard !phase.isBusy else { return }
        cancelledOffer?.cancel()
        cancelledOffer = nil
        if blocker != nil { refreshFromHost() }
        guard blocker == nil, hasFullAccess else { return }
        // An undelivered result stays visible until the user inserts or dismisses it.
        if case .ready = phase { return }
        guard let database, let coordinator else {
            phase = .failed(DictationFailure(.service, "Shared storage unavailable"))
            return
        }

        if isContinuous, continuous?.current?.isLive == true { return updateContinuous() } // Shown, not replaced.
        attachRecorder()

        let goesOn = isContinuous
        let reqID = UUID().uuidString.lowercased()
        let audioURL = database.recordingsDirectory.appendingPathComponent("\(reqID).wav")
        activeRequestID = reqID
        activeContext = context
        place = DictationPlace(target?.document)
        lastInsertedUndoInfo = nil
        resetCapturePresentation()
        phase = .recording

        captureTask = Task { @MainActor [weak self] in
            await self?.sounds.beforeStart()
            guard !Task.isCancelled, let self, self.activeRequestID == reqID else { return }

            // The stream carries complete preview snapshots. Keep the newest pending
            // snapshot and use one MainActor consumer to preserve delivery order.
            let (previews, continuation) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .bufferingNewest(1))
            let streamer = coordinator.startStreamingSession(context: context) { partial in
                continuation.yield(partial)
            }
            self.activeStreamer = streamer
            if streamer != nil {
                self.captionTask = Task { @MainActor [weak self] in
                    for await partial in previews {
                        guard !Task.isCancelled, let self, self.activeRequestID == reqID,
                              self.phase == .recording else { return }
                        self.partialTranscript = partial
                    }
                }
            }

            do {
                try await self.recorder.start(to: audioURL) { pcmChunk in
                    streamer?.enqueuePCM16_16kHz(pcmChunk)
                }
                guard self.activeRequestID == reqID else {
                    // Cancelling the old request already stopped its recorder generation.
                    streamer?.cancel()
                    return
                }
            } catch {
                guard self.activeRequestID == reqID else {
                    streamer?.cancel()
                    return
                }
                self.cancelDictation()
                var failure = DictationFailure(.microphone, error.localizedDescription)
                if goesOn {
                    if case WebMicRecorder.RecorderError.fileFailed = error {} else { failure = .noSoundHere }
                }
                self.phase = .failed(failure)
                return
            }

            let startedAt = ProcessInfo.processInfo.systemUptime
            self.microphoneName = self.recorder.microphoneName
            // Continuous dictation says "Listening" only once it hears something.
            self.isMicrophoneReady = !goesOn
            self.trackCapture(reqID: reqID, startedAt: startedAt)
        }
    }

    private func trackCapture(reqID: String, startedAt: TimeInterval) {
        captureTask = Task { @MainActor [weak self] in
            var reportedAt = 0.0
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
                guard !Task.isCancelled, let self, self.activeRequestID == reqID else { return }
                if self.recorder.wasInterrupted {
                    guard self.isMicrophoneReady else {
                        self.cancelDictation()
                        self.phase = .failed(.noSoundHere)
                        return
                    }
                    let saved = self.saveUnfinishedCapture()
                    self.cancelDictation()
                    self.phase = .failed(Self.interruptedFailure(savedID: saved))
                    return
                }
                let elapsed = ProcessInfo.processInfo.systemUptime - startedAt
                if !self.isMicrophoneReady {
                    if self.recorder.hasSound {
                        guard self.continuous?.register(reqID, styleID: self.pickedStyleID) == true else {
                            self.cancelDictation() // The app has just started one, which is shown instead.
                            self.updateContinuous()
                            return
                        }
                        self.registeredID = reqID
                        self.isMicrophoneReady = true
                    } else if elapsed >= WebMicDecisions.soundWait {
                        self.cancelDictation()
                        self.phase = .failed(.noSoundHere)
                        return
                    }
                }
                if self.registeredID != nil, elapsed - reportedAt >= 0.5 {
                    reportedAt = elapsed
                    guard self.reportOwn(reqID) else { return }
                }
                self.showProgress(level: self.recorder.inputLevel, seconds: elapsed)
                if DictationLimits.reachedCap(elapsed: elapsed) {
                    self.stopDictation(asked: false)
                    return
                }
            }
        }
    }

    /// Tells the shared file that this keyboard still records. False when it ended here: the Dictate control
    /// asked for that, or this process was stopped for so long that somebody else saved it.
    private func reportOwn(_ reqID: String) -> Bool {
        guard let continuous else { return true }
        let phase: ContinuousDictation.Phase?
        do { phase = try continuous.report(reqID, level: recorder.inputLevel, seconds: recorder.capturedSeconds) } catch { return true }
        switch phase {
        case .recording:
            return true
        case nil:
            registeredID = nil // What the file says about it is for the person to see.
            if recorder.finishNow() != nil { _ = try? coordinator?.keepContinuousDictation(reqID) }
            cancelDictation()
            updateContinuous()
        default:
            let saved = saveUnfinishedCapture()
            cancelDictation()
            let ending = saved == nil ? ContinuousDictation.Ending.noSpeech : .stopped
            self.phase = .failed(DictationFailure(.microphone, ending.message(saved: saved != nil), retryID: saved))
        }
        return false
    }

    /// `context` is the text around the cursor now. A continuous dictation may have started in another app.
    /// `asked` is false when the time limit stops it.
    func stopDictation(context finishContext: FieldContext? = nil, asked: Bool = true) {
        if phase == .recording, let continuousID { return finishContinuous(continuousID, context: finishContext) }
        guard phase == .recording, isMicrophoneReady, let reqID = activeRequestID else { return }
        captureTask?.cancel()
        captureTask = nil
        captionTask?.cancel()
        captionTask = nil
        unregister()

        let streamer = activeStreamer
        let context = activeContext
        activeContext = nil
        inputLevel = 0
        isMicrophoneReady = false
        phase = .processing

        let style = styleID
        processingTask?.cancel()
        // Strong, as in `finishContinuous`.
        processingTask = Task { @MainActor in
            let summary = await self.recorder.finish()
            guard !Task.isCancelled else {
                streamer?.cancel()
                if let summary { try? FileManager.default.removeItem(at: summary.url) }
                return
            }
            if let summary { self.recordedSeconds = summary.seconds } // Cancel needs its real length from here on.
            guard let coordinator = self.coordinator, let summary else {
                streamer?.cancel()
                self.endProcessing(reqID: reqID, phase: .failed(DictationFailure(.microphone, "Recording unavailable")))
                return
            }
            // An interrupted capture is never transcribed or pasted.
            if summary.interrupted {
                streamer?.cancel()
                let saved = self.save(summary, reqID: reqID)
                self.sounds.afterStop(asked: asked, kept: saved != nil)
                self.endProcessing(reqID: reqID, phase: .failed(Self.interruptedFailure(savedID: saved)))
                return
            }
            guard WebMicDecisions.hasSpeech(seconds: summary.seconds, speechSeconds: summary.speechSeconds) else {
                streamer?.cancel()
                try? FileManager.default.removeItem(at: summary.url)
                self.endProcessing(reqID: reqID, phase: .failed(DictationFailure(.microphone, summary.seconds < 0.3
                    ? "The mic picked up no audio" : "Didn't hear any speech")))
                return
            }
            self.sounds.afterStop(asked: asked, kept: true)
            let audioURL = summary.url
            let durationMS = max(200, Int(summary.seconds * 1000))
            // A capture cut short (not acknowledged, or a write failed) is shown, not auto-pasted.
            await self.deliver(reqID: reqID, complete: summary.complete) {
                try await coordinator.processRecording(
                    requestID: reqID,
                    audioURL: audioURL,
                    source: .iPhoneKeyboard,
                    durationMS: durationMS,
                    context: context,
                    toneOverrideID: style,
                    saveToNotes: false,
                    activeStreamer: streamer
                )
            }
        }
        startWatchdog(reqID: reqID)
    }

    /// Sends the failed recording again. The text goes where the cursor is now.
    func retryFailedDictation() {
        guard case .failed(let failure) = phase, let reqID = failure.retryID, let coordinator else { return }
        activeRequestID = reqID
        isRetry = true
        place = DictationPlace(target?.document)
        phase = .processing
        processingTask?.cancel()
        processingTask = Task { @MainActor in
            await self.deliver(reqID: reqID, complete: true) { try await coordinator.retryFailedItem(id: reqID) }
        }
        startWatchdog(reqID: reqID)
    }

    private func deliver(reqID: String, complete: Bool,
                         _ transcribe: () async throws -> DictationPipelineResult) async {
        do {
            let result = try await transcribe()
            guard !Task.isCancelled else { return }
            endProcessing(reqID: reqID, phase: .ready(.init(text: result.text, rawText: result.rawText,
                                                            mayAutoInsert: canAutoInsertNow() && complete,
                                                            styleNotice: coordinator?.notice(for: result))))
        } catch {
            guard !Task.isCancelled else { return }
            endProcessing(reqID: reqID, phase: .failed(DictationFailure(error, retryID: retryable(reqID))))
        }
    }

    private func retryable(_ id: String) -> String? {
        database?.historyItem(id: id)?.canRetry == true ? id : nil
    }

    /// A transcription that never answers must not leave the keyboard busy forever.
    private func startWatchdog(reqID: String) {
        processingWatchdog?.cancel()
        processingWatchdog = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: Self.processingDeadline) } catch { return }
            guard let self, self.activeRequestID == reqID, self.phase == .processing else { return }
            self.coordinator?.interrupt(requestID: reqID)
            self.processingTask?.cancel()
            self.activeStreamer?.cancel()
            let saved = self.retryable(reqID)
            self.endProcessing(reqID: reqID, phase: .failed(DictationFailure(
                .service, saved == nil ? "Transcription took too long" : "Took too long. Saved in Today.", retryID: saved)))
        }
    }

    /// Ends one request's processing with a terminal phase. Ignores a request that was already superseded.
    private func endProcessing(reqID: String, phase next: Phase) {
        guard activeRequestID == reqID else { return }
        processingWatchdog?.cancel()
        processingWatchdog = nil
        processingTask = nil
        activeStreamer = nil
        activeRequestID = nil
        isRetry = false
        resetCapturePresentation()
        phase = next
    }

    /// This keyboard's own recording is over, or stays here to be sent.
    private func unregister() {
        if let registeredID { continuous?.drop(registeredID) }
        registeredID = nil
    }

    /// Cancel, tapped by the person. A longer recording stays in Today with Retry, and nothing sends it unasked.
    func cancelKeepingRecording() {
        if let continuousID {
            cancelDictation()
            return offerCancelled(continuousID)
        }
        // It may fail just as Cancel is tapped. Then that one is meant.
        let failedID: String? = if case .failed(let failure) = phase { failure.retryID } else { nil }
        guard let reqID = activeRequestID ?? failedID, let coordinator, let database else { return cancelDictation() }
        let wasRetry = isRetry || activeRequestID == nil
        // Closes the file if it is still open. A start that never got to record deletes it here.
        let summary = wasRetry ? nil : recorder.finishNow()
        // A Retry or a failure was kept before, so its length does not matter.
        let seconds = wasRetry ? DictationCoordinator.keepOnCancel
            : summary?.seconds ?? (phase == .processing ? recordedSeconds : 0)
        let outcome = coordinator.cancelRecording(
            requestID: reqID, audioURL: summary?.url ?? database.recordingsDirectory.appendingPathComponent("\(reqID).wav"),
            seconds: seconds, source: .iPhoneKeyboard, styleID: pickedStyleID
        )
        isRetry = false // It is marked as cancelled above, not as interrupted.
        cancelDictation()
        if let message = DictationFailure.cancelled(outcome, id: reqID) { phase = .failed(message) }
    }

    /// The app or an earlier keyboard records this one, and saves it a moment after Cancel.
    private func offerCancelled(_ id: String) {
        cancelledOffer = Task { @MainActor [weak self] in
            for _ in 0..<30 {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                guard let self, !Task.isCancelled, self.phase == .warmIdle else { return }
                guard let item = self.database?.historyItem(id: id), item.state == .cancelled, item.canRetry else { continue }
                if let message = DictationFailure.cancelled(.kept, id: id) { self.phase = .failed(message) }
                return
            }
        }
    }

    /// Ends whatever is running and deletes a recording that is still open.
    func cancelDictation() {
        unregister()
        if let continuousID, let continuous, !continuous.cancel(continuousID),
           let taken = continuous.claim(continuousID) ?? (continuous.current?.id == continuousID ? continuous.takeNews() : nil) {
            // It had just been saved, or ended by a call or the limit. Nothing may send it now.
            coordinator?.dropContinuousDictation(taken.id, seconds: taken.seconds, styleID: taken.styleID)
        }
        continuousID = nil
        keyboardRecords = true
        // Cancelling a retry stops this attempt. The recording stays in History.
        if isRetry, let activeRequestID { coordinator?.interrupt(requestID: activeRequestID) }
        isRetry = false
        captureTask?.cancel()
        captureTask = nil
        captionTask?.cancel()
        captionTask = nil
        processingTask?.cancel()
        processingTask = nil
        processingWatchdog?.cancel()
        processingWatchdog = nil
        activeStreamer?.cancel()
        activeStreamer = nil
        activeRequestID = nil
        activeContext = nil
        place = DictationPlace()
        recorder.cancel()
        resetCapturePresentation()
        phase = .warmIdle
    }

    private func resetCapturePresentation() {
        partialTranscript = ""
        inputLevel = 0
        recordedSeconds = 0
        isMicrophoneReady = false
        microphoneName = ""
        pickedStyleID = nil
    }

    /// A style needs Full Access, a writing service and ordinary typing.
    var canRewrite: Bool { coordinator != nil && !privateTypingEnabled && credentials.loadConfig().hasWritingService }
    var hasWritingSettings: Bool { database != nil }

    /// Read when the keyboard opens, like `styles`.
    private(set) var rewriteStyles: [ToneProfile] = []

    func rewrite(_ source: String, style: ToneProfile) async throws -> CommandPipelineResult {
        guard canRewrite, let coordinator else { throw CancellationError() }
        return try await coordinator.rewriteSelection(selection: source, style: style, source: .iPhoneKeyboard,
                                                       includeVocabularyHint: false)
    }

    private(set) var writingSettingsRevision = 0

    var writingProfile: WritingProfile { database?.resolveWritingProfile(forBundleID: nil) ?? .init() }

    func updateWritingProfile(_ change: (inout WritingProfile) -> Void) {
        try? database?.updateWritingProfile(change)
        writingSettingsRevision += 1
    }

    var typedSnippetsEnabled: Bool {
        database?.getSettingBool(SnippetExpansion.typedEnabledSetting, default: false) ?? false
    }

    func setTypedSnippetsEnabled(_ enabled: Bool) {
        try? database?.setSettings([SnippetExpansion.typedEnabledSetting: enabled ? "true" : "false"])
        writingSettingsRevision += 1
    }

    func quickText(in text: String) -> TypedSnippetMatch? {
        guard !privateTypingEnabled, let database else { return nil }
        return database.quickTextMatch(in: text)
    }

    func typedSnippet(in text: String) -> TypedSnippetMatch? {
        guard !privateTypingEnabled, let database else { return nil }
        return SnippetExpansion.typedMatch(in: text, snippets: database.listSnippets(), enabled: typedSnippetsEnabled)
    }

    /// A light tap for each key. Read when the keyboard opens, because the app has the same switch.
    private(set) var hasKeyboardFeedback = false
    @ObservationIgnored private let sounds = InteractionSounds()

    func setKeyboardFeedback(_ isOn: Bool) {
        try? database?.setKeyboardFeedback(isOn)
        hasKeyboardFeedback = database?.hasKeyboardFeedback == true
    }

    private func loadFeedback() {
        sounds.load(from: database)
        database?.takeOverKeyboardFeedback(from: .standard)
        hasKeyboardFeedback = database?.hasKeyboardFeedback == true
    }

    private func loadStyles() {
        guard let database else { return }
        defaultStyleID = database.defaultStyleID(for: .keyboard)
        styles = database.pickerStyles(current: defaultStyleID)
        rewriteStyles = database.rewriteStyles()
    }

    func setDefaultStyle(_ id: String) {
        try? database?.setDefaultStyle(id, for: .keyboard)
        defaultStyleID = id
        pickedStyleID = nil
        if let continuousID { continuous?.setStyle(nil, for: continuousID) }
    }

    /// For this dictation. The default stays as it is.
    func pickStyle(_ id: String) {
        pickedStyleID = id
        if let running = continuousID ?? registeredID { continuous?.setStyle(id, for: running) }
    }

    func markInserted(text: String, rawText: String, styleNotice: String? = nil) {
        place = DictationPlace()
        lastInsertedUndoInfo = (text, rawText, styleNotice)
        phase = .warmIdle
    }

    /// The result could not be placed automatically (wrong field, or the field changed).
    /// Keep it on screen with an explicit Insert, instead of leaving it invisible.
    func keepResultForManualInsert() {
        guard case .ready(var ready) = phase, ready.mayAutoInsert else { return }
        ready.mayAutoInsert = false
        phase = .ready(ready)
    }

    /// Insert found no field. Keep the text and say so.
    func insertionFailed() {
        guard case .ready(var ready) = phase else { return }
        ready.mayAutoInsert = false
        ready.insertFailed = true
        phase = .ready(ready)
    }

    func clearUndoBanner() {
        lastInsertedUndoInfo = nil
    }

    /// A failure stays until it is seen: typing, editing or hiding the keyboard clears it.
    func clearFailure() {
        if case .failed = phase { phase = .warmIdle }
    }

    func dismissResult() {
        place = DictationPlace()
        phase = .warmIdle
    }
}
#endif
