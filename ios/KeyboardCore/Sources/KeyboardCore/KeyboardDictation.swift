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
        case failed(message: String)

        struct Ready: Equatable, Sendable {
            let text: String
            let rawText: String
            var mayAutoInsert: Bool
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
        case appGroupUnavailable(String)
        case notProvisioned

        var message: String {
            switch self {
            case .fullAccessOff:
                return "Turn on Full Access in Settings › Personal Flow"
            case .appGroupUnavailable:
                return "Shared storage unavailable"
            case .notProvisioned:
                return "Tap the gear, then Open App to scan the family code."
            }
        }
    }

    private(set) var hostRevision = 0
    private(set) var hostTextRevision: Int?
    public func hostFieldDidChange(textRevision: Int? = nil) {
        if appLaunch.hint != nil { appLaunch.reset() }
        hostTextRevision = textRevision
        hostRevision &+= 1
    }

    private(set) var phase: Phase = .warmIdle
    private(set) var blocker: Blocker?
    private(set) var activeToneID: String = "auto"
    private(set) var recordedSeconds: Double = 0
    private(set) var inputLevel: Float = 0
    private(set) var isMicrophoneReady = false
    private(set) var partialTranscript: String = ""
    /// Available after capture starts. This reflects route selection, not connection health.
    var showsWordsAfterRecording: Bool { isMicrophoneReady && activeStreamer == nil }
    private(set) var lastInsertedUndoInfo: (insertedText: String, rawText: String)?

    let appLaunch = KeyboardAppLaunch()
    private(set) var hasFullAccess: Bool
    private var appGroupProbe: AppGroup.Probe
    private let credentials: KeychainVault
    private var database: FlowDatabase?
    private var coordinator: DictationCoordinator?
    private let recorder: WebMicRecorder
    /// A capture that never reaches this much speech (in seconds) is treated as silence.
    static let minimumSpeechSeconds: Double = 0.25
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
    private var documentAtStart: (id: UUID?, revision: Int)?
    private let documentID: @MainActor () -> UUID?
    private let documentRevision: @MainActor () -> Int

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
        documentID: @escaping @MainActor () -> UUID?,
        documentRevision: @escaping @MainActor () -> Int
    ) {
        self.recorder = WebMicRecorder()
        self.hasFullAccess = hasFullAccess
        self.appGroupProbe = appGroup
        self.credentials = credentials
        self.documentID = documentID
        self.documentRevision = documentRevision
        self.database = hasFullAccess && appGroup.isUsable ? (try? FlowDatabase.defaultDatabase()) : nil
        self.coordinator = database.map { DictationCoordinator(database: $0, vault: credentials) }

        if let savedTone = database?.getSetting("ios_active_tone_id"), !savedTone.isEmpty {
            self.activeToneID = savedTone
        }

    }

    #if DEBUG
    enum TestAction: Equatable {
        case quickClean, openFormat, chooseFormat(QuickTextEdit), applyPreview, undoMessage, closeEditor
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
        self.documentID = { [weak target] in target?.documentID }
        self.documentRevision = { [weak target] in target?.documentRevision ?? 0 }
        self.database = coordinator.database
        self.coordinator = coordinator
        self.recorder = WebMicRecorder()
        self.recorder.syntheticToneHz = 440
    }
    #endif

    /// The keyboard's view hosts the hidden web view that does the capturing.
    public func attachMicHost(_ view: UIView) {
        recorder.attach(to: view)
    }

    /// A capture is discarded when the keyboard hides. Processing can finish in the background.
    public func keyboardDidHide() {
        appLaunch.reset()
        if phase == .recording { cancelDictation() }
    }

    func canAutoInsertNow() -> Bool {
        guard let documentAtStart, let id = documentAtStart.id else { return false }
        return documentID() == id && documentRevision() == documentAtStart.revision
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
        guard hasFullAccess, appGroupProbe.isUsable, let database else {
            updateBlocker(provisioned: false)
            return
        }
        activeToneID = database.getSetting("ios_active_tone_id").flatMap { $0.isEmpty ? nil : $0 } ?? "auto"
        updateBlocker(provisioned: (try? credentials.loadConfigOrThrow().hasAnyTranscriptionKey) == true)
    }

    private func updateBlocker(provisioned: Bool) {
        if !hasFullAccess {
            blocker = .fullAccessOff
        } else if !appGroupProbe.isUsable || database == nil {
            blocker = .appGroupUnavailable(appGroupProbe.detail ?? appGroupProbe.availability.rawValue)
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
            phase = .failed(message: "Shared storage unavailable.")
            return
        }

        let reqID = UUID().uuidString.lowercased()
        let audioURL = database.recordingsDirectory.appendingPathComponent("\(reqID).wav")
        activeRequestID = reqID
        activeContext = context
        documentAtStart = (documentID(), documentRevision())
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
                self.phase = .failed(message: "Mic start failed: \(error.localizedDescription)")
                return
            }

            let startedAt = ProcessInfo.processInfo.systemUptime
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
                    self.cancelDictation(recordStats: true)
                    self.phase = .failed(message: "The mic was interrupted. Nothing was pasted.")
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

        let tone = activeToneID
        processingTask?.cancel()
        processingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let summary = await self.recorder.finish()
            guard !Task.isCancelled else {
                streamer?.cancel()
                if let summary { try? FileManager.default.removeItem(at: summary.url) }
                return
            }
            guard let coordinator = self.coordinator, let summary else {
                streamer?.cancel()
                self.endProcessing(reqID: reqID, phase: .failed(message: "Recording unavailable."))
                return
            }
            // An interrupted capture is never transcribed or pasted.
            if summary.interrupted {
                streamer?.cancel()
                try? FileManager.default.removeItem(at: summary.url)
                self.endProcessing(reqID: reqID, phase: .failed(message: "The mic was interrupted. Nothing was pasted."))
                return
            }
            // Silence guard: never send silence on, or a transcriber may invent text. Judged by
            // speech duration (frames above a noise floor), not one loud sample.
            if summary.seconds < 0.3 || summary.speechSeconds < Self.minimumSpeechSeconds {
                streamer?.cancel()
                try? FileManager.default.removeItem(at: summary.url)
                self.endProcessing(reqID: reqID, phase: .failed(message: summary.seconds < 0.3
                    ? "The mic didn't pick up any audio. Nothing was pasted."
                    : "Didn't hear any speech. Nothing was pasted."))
                return
            }
            let audioURL = summary.url
            let durationMS = max(200, Int(summary.seconds * 1000))
            do {
                let res = try await coordinator.processRecording(
                    requestID: reqID,
                    audioURL: audioURL,
                    source: .iPhoneKeyboard,
                    durationMS: durationMS,
                    context: context,
                    toneOverrideID: tone,
                    saveToNotes: false,
                    activeStreamer: streamer
                )
                guard !Task.isCancelled else { return }
                // A capture cut short (not acknowledged, or a write failed) is shown, not auto-pasted.
                let mayAuto = self.canAutoInsertNow() && summary.complete
                self.endProcessing(reqID: reqID, phase: .ready(.init(text: res.text, rawText: res.rawText, mayAutoInsert: mayAuto)))
            } catch {
                guard !Task.isCancelled else { return }
                let message = error is CancellationError ? "Transcription was interrupted. Check History." : error.localizedDescription
                self.endProcessing(reqID: reqID, phase: .failed(message: message))
            }
        }

        // Watchdog: a transcription that never answers must not leave the keyboard busy forever.
        processingWatchdog?.cancel()
        processingWatchdog = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: Self.processingDeadline) } catch { return }
            guard let self, self.activeRequestID == reqID, self.phase == .processing else { return }
            self.processingTask?.cancel()
            self.activeStreamer?.cancel()
            self.endProcessing(reqID: reqID, phase: .failed(message: "Transcription took too long. Check History."))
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
        resetCapturePresentation()
        phase = next
    }

    func cancelDictation() {
        cancelDictation(recordStats: false)
    }

    private func cancelDictation(recordStats: Bool) {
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
        documentAtStart = nil
        recorder.cancel(recordStats: recordStats)
        resetCapturePresentation()
        phase = .warmIdle
    }

    private func resetCapturePresentation() {
        partialTranscript = ""
        inputLevel = 0
        recordedSeconds = 0
        isMicrophoneReady = false
    }

    var canRewrite: Bool { coordinator != nil && !privateTypingEnabled }
    var hasWritingSettings: Bool { database != nil }

    func rewrite(_ source: String, preset: WritingTransformPreset) async throws -> CommandPipelineResult {
        guard canRewrite, let coordinator else { throw CancellationError() }
        return try await coordinator.rewriteSelection(selection: source, instruction: preset.spec.instruction,
                                                       transform: preset.spec, source: .iPhoneKeyboard,
                                                       includeVocabularyHint: false)
    }

    private(set) var writingSettingsRevision = 0

    var writingProfile: WritingProfile { database?.resolveWritingProfile(forBundleID: nil) ?? .init() }

    func setWritingProfile(_ profile: WritingProfile) {
        try? database?.setWritingProfile(profile)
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

    func setTone(_ toneID: String) {
        activeToneID = toneID
        try? database?.setSettings(["ios_active_tone_id": toneID])
    }

    func markInserted(text: String, rawText: String) {
        documentAtStart = nil
        lastInsertedUndoInfo = (text, rawText)
        phase = .warmIdle
    }

    /// The result could not be placed automatically (wrong field, or the field changed).
    /// Keep it on screen with an explicit Insert, instead of leaving it invisible.
    func keepResultForManualInsert() {
        guard case .ready(var ready) = phase, ready.mayAutoInsert else { return }
        ready.mayAutoInsert = false
        phase = .ready(ready)
    }

    func clearUndoBanner() {
        lastInsertedUndoInfo = nil
    }

    func dismissResult() {
        documentAtStart = nil
        phase = .warmIdle
    }
}
#endif
