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
    private let recorder: WebMicRecorder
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
        self.appGroupProbe = AppGroup.probe()
        self.credentials = coordinator.vault
        self.target = target
        self.database = coordinator.database
        self.coordinator = coordinator
        self.recorder = WebMicRecorder()
        self.recorder.syntheticToneHz = 440
        loadStyles()
    }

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
        recorder.attach(to: view)
    }

    /// Speech already heard is kept in History when the keyboard hides, and never inserted.
    /// Processing can finish in the background.
    public func keyboardDidHide() {
        appLaunch.reset()
        clearFailure()
        guard phase == .recording else { return }
        saveUnfinishedCapture()
        cancelDictation()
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
        DictationFailure(.microphone, savedID == nil ? "The mic was interrupted" : "Mic interrupted. Saved in Records.",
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
        let swipeEnabled = UserDefaults.standard.object(forKey: "swipeTypingEnabled") as? Bool ?? true
        refreshSwipeWords(enabled: swipeEnabled)
        // The companion app can rotate or remove keys while iOS keeps this extension alive.
        guard hasFullAccess, appGroupProbe.isUsable, database != nil else {
            updateBlocker(provisioned: false)
            return
        }
        loadStyles()
        coordinator?.syncUnsentDictations()
        updateBlocker(provisioned: (try? credentials.loadConfigOrThrow().hasAnyTranscriptionKey) == true)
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
        if blocker != nil { refreshFromHost() }
        guard blocker == nil, hasFullAccess else { return }
        // An undelivered result stays visible until the user inserts or dismisses it.
        if case .ready = phase { return }
        guard let database, let coordinator else {
            phase = .failed(DictationFailure(.service, "Shared storage unavailable"))
            return
        }

        let reqID = UUID().uuidString.lowercased()
        let audioURL = database.recordingsDirectory.appendingPathComponent("\(reqID).wav")
        activeRequestID = reqID
        activeContext = context
        place = DictationPlace(target?.document)
        lastInsertedUndoInfo = nil
        resetCapturePresentation()
        phase = .recording

        captureTask = Task { @MainActor [weak self] in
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
                self.phase = .failed(DictationFailure(.microphone, error.localizedDescription))
                return
            }

            let startedAt = ProcessInfo.processInfo.systemUptime
            self.microphoneName = self.recorder.microphoneName
            self.isMicrophoneReady = true
            self.trackCapture(reqID: reqID, startedAt: startedAt)
        }
    }

    private func trackCapture(reqID: String, startedAt: TimeInterval) {
        captureTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
                guard !Task.isCancelled, let self, self.activeRequestID == reqID else { return }
                if self.recorder.wasInterrupted {
                    let saved = self.saveUnfinishedCapture()
                    self.cancelDictation()
                    self.phase = .failed(Self.interruptedFailure(savedID: saved))
                    return
                }
                self.inputLevel = self.recorder.inputLevel
                self.recordedSeconds = ProcessInfo.processInfo.systemUptime - startedAt
                if DictationLimits.reachedCap(elapsed: self.recordedSeconds) {
                    self.stopDictation()
                    return
                }
            }
        }
    }

    func stopDictation() {
        guard phase == .recording, isMicrophoneReady, let reqID = activeRequestID else { return }
        captureTask?.cancel()
        captureTask = nil
        captionTask?.cancel()
        captionTask = nil

        let streamer = activeStreamer
        let context = activeContext
        activeContext = nil
        inputLevel = 0
        isMicrophoneReady = false
        phase = .processing

        let style = styleID
        processingTask?.cancel()
        processingTask = Task { @MainActor [weak self] in
            guard let self else { return }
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
                self.endProcessing(reqID: reqID, phase: .failed(Self.interruptedFailure(savedID: self.save(summary, reqID: reqID))))
                return
            }
            guard WebMicDecisions.hasSpeech(seconds: summary.seconds, speechSeconds: summary.speechSeconds) else {
                streamer?.cancel()
                try? FileManager.default.removeItem(at: summary.url)
                self.endProcessing(reqID: reqID, phase: .failed(DictationFailure(.microphone, summary.seconds < 0.3
                    ? "The mic picked up no audio" : "Didn't hear any speech")))
                return
            }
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
        processingTask = Task { @MainActor [weak self] in
            await self?.deliver(reqID: reqID, complete: true) { try await coordinator.retryFailedItem(id: reqID) }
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
                .service, saved == nil ? "Transcription took too long" : "Took too long. Saved in Records.", retryID: saved)))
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

    /// Cancel, tapped by the person. A longer recording stays in Records with Retry, and nothing sends it unasked.
    func cancelKeepingRecording() {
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

    /// Ends whatever is running and deletes a recording that is still open.
    func cancelDictation() {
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
    }

    /// For this dictation. The default stays as it is.
    func pickStyle(_ id: String) { pickedStyleID = id }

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
