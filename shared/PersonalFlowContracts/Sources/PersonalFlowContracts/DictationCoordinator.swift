import Foundation
import os
#if canImport(AVFoundation)
@preconcurrency import AVFoundation
#endif

public struct DictationPipelineResult: Sendable, Equatable {
    public let item: HistoryItem
    public let text: String
    public let rawText: String
    public let polished: Bool
    /// One plain sentence when the style was refused and the spoken words were kept.
    public let styleNotice: String?
    /// Why, for checks that must tell a refusal from a service that did not answer.
    public let refusal: StyleRefusal?
    /// The digits that may stand for what was spoken, for the style check: "fifteen" is 15, and "one" is 1, 1:00 or 13:00.
    public static func digits(spoken: String, beside written: String) -> Set<String> {
        let numbers = StyleGuard.numbers(in: spoken, beside: written)
        return Set(numbers + numbers.compactMap(Int.init).filter { $0 < 12 }.map { String($0 + 12) } + ["1", "00"])
    }

    public init(item: HistoryItem, text: String, rawText: String, polished: Bool,
                styleNotice: String? = nil, refusal: StyleRefusal? = nil) {
        self.item = item
        self.text = text
        self.rawText = rawText
        self.polished = polished
        self.styleNotice = styleNotice
        self.refusal = refusal
    }

    /// Words already in History.
    init(stored item: HistoryItem, styles: [ToneProfile]) {
        let refusal = item.polishSkippedReason.flatMap(StyleRefusal.init(code:))
        self.init(item: item, text: item.deliveredText, rawText: item.rawText,
                  polished: item.polishModel != nil && item.polishSkippedReason == nil,
                  styleNotice: refusal?.notice(style: styles.first { $0.id == item.toneID }?.name ?? "Cleanup"), refusal: refusal)
    }
}

public struct CommandPipelineResult: Sendable, Equatable {
    public let item: HistoryItem
    public let rewrittenText: String
    public let verdict: GuardVerdict
    public let unchanged: Bool
    /// What to look at after a spoken edit, in one short sentence.
    public let notice: String?

    public init(item: HistoryItem, rewrittenText: String, verdict: GuardVerdict, unchanged: Bool, notice: String? = nil) {
        self.notice = notice
        self.item = item
        self.rewrittenText = rewrittenText
        self.verdict = verdict
        self.unchanged = unchanged
    }
}

public final class DictationCoordinator: Sendable {
    public let database: FlowDatabase
    public let vault: KeychainVault
    private let transcriber: OpenAITranscriber
    private let polisher: AnthropicPolisher
    public let sync: EncryptedGistSync
    private let syncGate = SyncGate()
    /// Recordings this process is transcribing. The database decides between processes.
    private let active = OSAllocatedUnfairLock(initialState: Set<String>())
    private let stopReasons = OSAllocatedUnfairLock(initialState: [String: FlowDatabase.StopReason]())
    private let retryLog = OSAllocatedUnfairLock(initialState: [String: (count: Int, next: Date)]())
    private let started = Date()
    private let lastSweep = OSAllocatedUnfairLock(initialState: Date.distantPast)
    /// The one sync that the dictations since the last one share.
    private let waitingSync = OSAllocatedUnfairLock(initialState: Task<Void, Never>?.none)
    /// The shortest time between two syncs that only dictations asked for.
    private let dictationSyncGap: TimeInterval
    private let syncStatus = OSAllocatedUnfairLock(initialState: (error: String?.none, attempted: Date.distantPast, running: 0, failures: 0, counted: Date.distantPast))

    /// Posted on the main actor after every background sync. `lastSyncError` says how it went.
    public static let syncDidFinish = Notification.Name("PersonalFlowSyncDidFinish")
    /// Posted when no sync is running or waiting any more. A change made during one is sent by the next.
    public static let syncsDidEnd = Notification.Name("PersonalFlowSyncsDidEnd")

    /// Until when a dictation that somebody waits for goes straight to light cleanup, and why Claude did not answer.
    private let claudePause = OSAllocatedUnfairLock(initialState: (until: ContinuousClock.now, reason: ""))
    private static let pausing: Set<String> = Set(["timeout", "unauthorized", "billing", "rate_limited", "provider_unavailable", "network_unreachable", "invalid_response"].map { "polish_" + $0 })

    private let polishLimit: @Sendable (String) -> TimeInterval
    /// How long Retry waits for an attempt that is already running. Under the keyboard's own limit.
    private let claimWait: Duration
    /// Connects Deepgram's live stream.
    let liveFactory: any RealtimeWebSocketFactory

    public convenience init(
        database: FlowDatabase,
        vault: KeychainVault = KeychainVault(),
        transport: CloudHTTPTransport = URLSessionCloudTransport()
    ) {
        self.init(database: database, vault: vault, transport: transport,
                  polishLimit: { min(20, 6 + Double($0.count) / 300) })
    }

    init(
        database: FlowDatabase,
        vault: KeychainVault = KeychainVault(),
        transport: CloudHTTPTransport = URLSessionCloudTransport(),
        polishLimit: @escaping @Sendable (String) -> TimeInterval,
        claimWait: Duration = .seconds(60),
        dictationSyncGap: TimeInterval = 300,
        liveFactory: any RealtimeWebSocketFactory = URLSessionRealtimeWebSocketFactory()
    ) {
        self.liveFactory = liveFactory
        self.dictationSyncGap = dictationSyncGap
        self.claimWait = claimWait
        self.polishLimit = polishLimit
        self.database = database
        self.vault = vault
        self.transcriber = OpenAITranscriber(transport: transport)
        self.polisher = AnthropicPolisher(transport: transport)
        self.sync = EncryptedGistSync(transport: transport)
    }

    /// `keepsEveryVoice`: no word is left out, whatever the setting says. For speech whose recording is not
    /// kept or whose words go into an existing note, because a word left out there could not be brought back.
    public func startStreamingSession(
        context: FieldContext? = nil,
        keepsEveryVoice: Bool = false,
        onPartialTranscript: (@Sendable (String) -> Void)? = nil
    ) -> (any RealtimeTranscriptionStreamer)? {
        let config = vault.loadConfig()
        // A style picked for this one dictation is not known yet.
        let rewrites = database.resolveTone(forBundleID: context?.bundleID, overrideToneID: nil)?.rewrites ?? false
        Task { await polisher.prewarm(config: config, rewrites: rewrites) }
        guard config.realtimeStreamingEnabled else { return nil }

        // Boost the dictionary terms the field already mentions, plus starred and taught terms
        // (TextPipeline.recognitionBoostHint). Boosting the whole dictionary before any speech
        // is heard lets the model hear names that were never said.
        let vocab = database.listVocabulary()
        let contextText = Self.transcriptionContext(context)
        let vocabHint = TextPipeline.recognitionBoostHint(vocab, in: contextText)

        if config.hasDeepgramKey {
            let streamer = DeepgramRealtimeStreamer(
                apiKey: config.deepgramKey,
                model: "nova-3",
                vocabularyHint: vocabHint,
                nearVoiceOnly: config.nearVoiceOnly && !keepsEveryVoice,
                factory: liveFactory,
                onPartialTranscript: onPartialTranscript
            )
            Task { await streamer.start() }
            return streamer
        }

        // Without a Deepgram key there are no live words. The saved recording is transcribed after Done.
        return nil
    }

    /// How long somebody waits for selected text to be rewritten.
    public static let commandTimeLimit: TimeInterval = 60

    /// How long somebody waits for a dictation before the recording is kept for Retry. A longer one takes longer to send.
    public static func timeLimit(durationMS: Int) -> TimeInterval { 40 + Double(durationMS) / 4000 }

    /// Ends processing without giving up the recording: the row becomes retryable instead of cancelled.
    /// Call it just before cancelling the task, for a timeout or an app about to be suspended.
    public func interrupt(requestID: String) { stop(requestID, .interrupted) }

    private func stop(_ requestID: String, _ reason: FlowDatabase.StopReason) {
        stopReasons.withLock { $0[requestID] = reason }
        // Another process may be transcribing it while this one only waits. That attempt goes on.
        guard active.withLock({ $0.contains(requestID) }) else { return }
        try? database.markStopped(id: requestID, reason)
    }

    /// Cancel is often pressed by mistake or for something else. From this length on, both apps keep a
    /// cancelled recording in History instead of deleting it.
    public static let keepOnCancel: TimeInterval = 3

    /// Esc on the Mac, or Cancel on the iPhone. The recording stays in History with Retry, whether
    /// or not transcription had started, and is never sent unasked. Call it just before cancelling the
    /// task. Returns false, leaving the file alone, when there is too little audio to be speech.
    public func cancelKeepingRecording(
        requestID: String, audioURL: URL, source: AudioSourceKind, context: FieldContext? = nil, styleID: String? = nil
    ) throws -> Bool {
        let reason = FlowDatabase.StopReason.cancelled(onMac: source.isMac)
        stop(requestID, reason)
        if database.historyItem(id: requestID) != nil {
            // It had just failed, or was a Retry that had not begun. The app would send it again by itself.
            try database.markStopped(id: requestID, reason, afterFailure: true)
            return true
        }
        return try save(requestID: requestID, audioURL: audioURL, source: source, state: .cancelled,
                        code: reason.code, message: reason.message, context: context, styleID: styleID) != nil
    }

    public enum CancelledRecording: Equatable, Sendable {
        case dropped, kept
        /// Kept as a file that could not be added to History.
        case unsaved
    }

    /// Cancel on the iPhone, for the keyboard and for a Quick Note. It sits beside Done, so it follows the same
    /// rule as Esc on the Mac while recording: from `keepOnCancel` on, the recording waits in History with Retry.
    /// A shorter one is deleted, unless it is in History already.
    public func cancelRecording(
        requestID: String, audioURL: URL, seconds: Double, source: AudioSourceKind, styleID: String? = nil
    ) -> CancelledRecording {
        do {
            if seconds >= Self.keepOnCancel,
               try cancelKeepingRecording(requestID: requestID, audioURL: audioURL, source: source, styleID: styleID) {
                return .kept
            }
        } catch {
            return .unsaved
        }
        if database.historyItem(id: requestID) == nil {
            try? FileManager.default.removeItem(at: audioURL)
        } else {
            try? database.markStopped(id: requestID, .cancelled(onMac: source.isMac), afterFailure: true)
        }
        return .dropped
    }

    /// Takes the recording, or waits for whoever has it so that it is uploaded and paid for once.
    /// Returns `.started` or `.settled`. The caller must release a started recording.
    private func claim(_ item: HistoryItem) async throws -> FlowDatabase.RecordingClaim {
        let deadline = ContinuousClock.now + claimWait
        var waited = false
        while true {
            if active.withLock({ $0.insert(item.id).inserted }) {
                var started = false
                defer { if !started { release(item.id) } }
                try Task.checkCancellation()
                let claim = try database.claimRecording(item, afterWaiting: waited)
                if case .started = claim { started = true }
                if claim != .inProgress { return claim }
            }
            guard ContinuousClock.now < deadline else {
                throw CloudError(code: "busy_timeout", message: "This dictation is still being transcribed. It will be in Personal Flow when it is done.",
                                 retryable: true)
            }
            waited = true
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    private func release(_ id: String) { active.withLock { _ = $0.remove(id) } }

    /// Keeps speech from a capture that failed partway. The file moves into History as a retryable
    /// item. Returns nil, leaving the file alone, when there is too little audio to be speech.
    @discardableResult
    public func saveForRetry(
        requestID: String, audioURL: URL, source: AudioSourceKind,
        code: String, message: String, context: FieldContext? = nil, styleID: String? = nil
    ) throws -> HistoryItem? {
        try save(requestID: requestID, audioURL: audioURL, source: source, state: .failedRetryable,
                 code: code, message: message, context: context, styleID: styleID)
    }

    private func save(
        requestID: String, audioURL: URL, source: AudioSourceKind, state: FlowRequestState,
        code: String, message: String, context: FieldContext?, styleID: String?
    ) throws -> HistoryItem? {
        guard let info = WAVRepair.repairIfUnfinished(audioURL),
              info.durationMS >= FlowDatabase.orphanMinimumAudioMS else { return nil }
        let item = HistoryItem(
            id: requestID, source: source, state: state,
            audioRelPath: try persistAudioToDatabaseFolder(requestID: requestID, sourceURL: audioURL),
            appBundleID: context?.bundleID, appName: context?.appName,
            toneID: styleID, // Only when one was picked for it. Retry uses the default otherwise.
            errorCode: code, errorMessage: message, durationMS: info.durationMS
        )
        try database.savePipelineHistory(item)
        return item
    }

    /// The live words, or the saved recording when the live service failed or heard nothing in audio
    /// that does hold sound. A Mac recording with no sound in it is not sent (`refuseSilence`), unless
    /// the person asked again. `isInstruction` is speech that is not kept: how to change selected text,
    /// or a command for the Mac.
    private func transcribe(
        streamer: (any RealtimeTranscriptionStreamer)?, audioURL: URL, durationMS: Int, config: CloudConfig,
        source: AudioSourceKind, askedAgain: Bool = false, isInstruction: Bool = false
    ) async throws -> TranscriptionResult {
        // Cleanup comes after this and needs a few seconds too.
        let deadline = ContinuousClock.now + .seconds(Self.timeLimit(durationMS: durationMS) - 10)
        // A service works on a long recording for longer before it says anything.
        let silence = 10 + Double(durationMS) / 10_000
        guard let streamer else {
            if !askedAgain { try Self.refuseSilence(audioURL, from: source, isInstruction: isInstruction) }
            return try await transcribeSavedAudio(audioURL, config: config, silence: silence, deadline: deadline)
        }
        do {
            let live = try await streamer.finish()
            try Task.checkCancellation()
            return live
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if (error as? CloudError)?.code == "no_speech", !RecordedSound.mayHoldSpeech(audioURL) { throw error }
            // A stream that failed gave no verdict, even if it showed words before it broke.
            if !askedAgain { try Self.refuseSilence(audioURL, from: source, isInstruction: isInstruction) }
            return try await transcribeSavedAudio(audioURL, config: config, silence: silence, deadline: deadline)
        }
    }

    /// The code of a Mac recording that was too quiet to send. iPhone notes use the same code.
    static let quietRecordingCode = "audio_quiet"

    /// A transcriber given silence invents words, and the Mac would paste them. The keyboard and the
    /// iPhone check a recording for sound before it gets here. The Mac does not, so a Mac recording
    /// with no sound in it is not sent when no live service has given a verdict on it.
    ///
    /// A dictation held back this way may be a soft voice, so it is kept like any recording that was
    /// not transcribed: listed in Records, never removed for its age, and sent when the person asks
    /// again. A spoken instruction is not kept by its caller, so it ends as "no speech". A recording
    /// that cannot be read is sent as before.
    private static func refuseSilence(_ audioURL: URL, from source: AudioSourceKind, isInstruction: Bool) throws {
        guard source.isMac, let peak = RecordedSound.peak(audioURL), peak < RecordedSound.quietPeak else { return }
        if isInstruction {
            throw CloudError(code: "no_speech", message: "No speech was heard in this recording.", retryable: false)
        }
        throw CloudError(code: quietRecordingCode,
                         message: "This recording is very quiet. It is saved. Choose Retry to transcribe it anyway.",
                         retryable: true)
    }

    private func markCancelled(_ item: inout HistoryItem) {
        let id = item.id
        if let reason = stopReasons.withLock({ $0.removeValue(forKey: id) }) {
            item.state = reason.state
            item.errorCode = reason.code
            item.errorMessage = reason.message
        } else {
            item.state = .cancelled
            item.errorCode = nil
            item.errorMessage = nil
        }
        item.updatedAt = Date()
        try? database.savePipelineHistory(item)
    }

    private func stopIfCancelled(_ item: inout HistoryItem) throws {
        let id = item.id
        // The reason is there a moment before the task is cancelled.
        guard Task.isCancelled || stopReasons.withLock({ $0[id] != nil }) else { return }
        markCancelled(&item)
        throw CancellationError()
    }

    public func processRecording(
        requestID: String = UUID().uuidString.lowercased(),
        audioURL: URL,
        source: AudioSourceKind,
        durationMS: Int,
        context: FieldContext? = nil,
        toneOverrideID: String? = nil,
        saveToNotes: Bool = false,
        activeStreamer: (any RealtimeTranscriptionStreamer)? = nil
    ) async throws -> DictationPipelineResult {
        try await processRecording(
            requestID: requestID, audioURL: audioURL, source: source, durationMS: durationMS, context: context,
            toneOverrideID: toneOverrideID, saveToNotes: saveToNotes, activeStreamer: activeStreamer, askedAgain: false)
    }

    /// `askedAgain` is a Retry from Records: the person wants this recording transcribed even if it looks
    /// silent. A recording that was held back once is also sent the next time, whichever Retry asked.
    private func processRecording(
        requestID: String,
        audioURL: URL,
        source: AudioSourceKind,
        durationMS: Int,
        context: FieldContext?,
        toneOverrideID: String?,
        saveToNotes: Bool,
        activeStreamer: (any RealtimeTranscriptionStreamer)?,
        askedAgain: Bool
    ) async throws -> DictationPipelineResult {
        defer { activeStreamer?.cancel() }
        // What stopped an earlier attempt does not stop this one. While that attempt is still ending, it needs its reason.
        if !active.withLock({ $0.contains(requestID) }) {
            stopReasons.withLock { _ = $0.removeValue(forKey: requestID) }
        }
        try Task.checkCancellation()
        // Read before this attempt replaces what the last one stored.
        let askedAgain = askedAgain || database.historyItem(id: requestID)?.errorCode == Self.quietRecordingCode
        let config = vault.loadConfig()
        let relPath = try persistAudioToDatabaseFolder(requestID: requestID, sourceURL: audioURL)
        let persistedURL = database.recordingsDirectory.appendingPathComponent(relPath)

        // The iPhone never knows which app is in front, so its keyboard and its notes have a default of their own.
        let picked = toneOverrideID ?? (source.isMac ? nil : database.defaultStyleID(for: source.stylePlace))
        let tone = database.resolveTone(forBundleID: context?.bundleID, overrideToneID: picked)
        let profile = database.resolveWritingProfile(forBundleID: context?.bundleID)
        var item = HistoryItem(
            id: requestID,
            source: saveToNotes ? (source.isMac ? .macNote : .iPhoneNote) : source,
            state: .transcribing,
            audioRelPath: relPath,
            appBundleID: context?.bundleID,
            appName: context?.appName,
            toneID: tone?.id,
            durationMS: durationMS
        )
        switch try await claim(item) {
        case .started(let claimed): item = claimed
        case .settled(let earlier) where FlowRequestState.finished.contains(earlier.state):
            return DictationPipelineResult(stored: earlier, styles: database.listTones())
        case .settled(let earlier):
            throw CloudError(code: earlier.errorCode ?? "cancelled",
                             message: earlier.errorMessage ?? "This dictation was cancelled.", retryable: true)
        case .inProgress: throw CancellationError() // `claim` waits instead of returning this.
        }
        defer {
            stopReasons.withLock { _ = $0.removeValue(forKey: requestID) }
            release(requestID)
        }

        let asrResult: TranscriptionResult
        do {
            asrResult = try await transcribe(streamer: activeStreamer, audioURL: persistedURL, durationMS: durationMS,
                                             config: config, source: source, askedAgain: askedAgain)
        } catch is CancellationError {
            markCancelled(&item)
            throw CancellationError()
        } catch {
            let cloudErr = error as? CloudError
                ?? CloudError(code: "network_unreachable", message: error.localizedDescription, retryable: true)
            // Silence is not a failure to list, though its audio can still be retried (`canRetry`).
            item.state = cloudErr.code == "no_speech" ? .cancelled : .failedRetryable
            item.errorCode = cloudErr.code
            item.errorMessage = cloudErr.message
            item.updatedAt = Date()
            try? database.savePipelineHistory(item)
            // Cancelled as it failed. A failure would be sent again without asking.
            try stopIfCancelled(&item)
            throw cloudErr
        }

        item.rawText = asrResult.text
        item.asrModel = asrResult.model
        item.asrMS = asrResult.durationMS
        item.state = .polishing
        item.updatedAt = Date()
        try database.savePipelineHistory(item)

        // Cancelled while transcribing: no polish call (a paid request) and no pasted result.
        try stopIfCancelled(&item)

        let styled: StyledText
        do {
            styled = try await write(asrResult.text, in: tone, context: context, profile: profile,
                                     config: asrResult.model == OfflineEnglish.model ? CloudConfig() : config)
        } catch {
            markCancelled(&item)
            throw CancellationError()
        }
        let finalText = styled.text
        styled.record(in: &item)

        // A provider may finish as Cancel arrives. Commit only while the request is active.
        try stopIfCancelled(&item)
        item.deliveredText = finalText
        item.wordCount = finalText.split(whereSeparator: { $0.isWhitespace }).count
        item.state = saveToNotes ? .savedToNotes : .delivered
        item.errorCode = nil
        item.errorMessage = nil
        item.updatedAt = Date()
        let note = saveToNotes ? QuickNote(id: requestID, title: makeNoteTitle(from: finalText), body: finalText) : nil
        do {
            try database.savePipelineHistory(item, note: note)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Preserve the source recording and make a transient storage error retryable.
            item.deliveredText = ""
            item.wordCount = 0
            item.state = .failedRetryable
            item.errorCode = "storage_failed"
            item.errorMessage = error.localizedDescription
            try? database.savePipelineHistory(item)
            try stopIfCancelled(&item)
            throw error
        }

        syncAfterDictation()
        return DictationPipelineResult(
            item: item,
            text: finalText,
            rawText: asrResult.text,
            polished: styled.polished,
            styleNotice: styled.refusal?.notice(style: styled.style?.name ?? "Cleanup"),
            refusal: styled.refusal
        )
    }

    /// What to say about a finished dictation: that words were left out of it, which nobody would look for, and that its
    /// style was not used, each on a line of its own. News that is told only once waits until there is neither.
    /// Call it where the person sees the answer, because the news counts as told from then on.
    public func notice(for result: DictationPipelineResult) -> String? {
        let lines = [result.item.leftOutNotice, result.styleNotice].compactMap(\.self)
        if !lines.isEmpty { return lines.joined(separator: "\n") }
        if let news = database.takeStyleNews() { return news }
        guard result.polished, let style = database.listTones().first(where: { $0.id == result.item.toneID }) else { return nil }
        return database.takeRewriteNews(for: style)
    }

    /// What a style made of dictated words.
    private struct StyledText {
        /// The style that was used. Saying "structure prompt:" can change it.
        var style: ToneProfile?
        /// What to deliver: the style's text, or the spoken words when it was refused.
        var text: String
        var written: String?
        var model: String?
        var durationMS = 0
        var skippedReason: String?
        var refusedByGuard = false

        var polished: Bool { written != nil && skippedReason == nil }
        var refusal: StyleRefusal? { skippedReason.flatMap(StyleRefusal.init(code:)) }

        func record(in item: inout HistoryItem) {
            item.toneID = style?.id
            item.polishedText = written ?? text
            item.polishModel = model
            item.polishMS = durationMS
            item.polishSkippedReason = skippedReason
            item.semanticGuardTriggered = refusedByGuard
        }
    }

    /// Formats the recognizer's text and writes it in a style. Only a cancelled task throws. When the style
    /// is refused or no service answers, the result is the spoken words with their local formatting. When only Claude
    /// does not answer for a style that rewrites, it is what light cleanup makes of them. Both say so.
    private func write(
        _ rawText: String, in tone: ToneProfile?, context: FieldContext?, profile: WritingProfile, config: CloudConfig,
        isPasteWaiting: Bool = true
    ) async throws -> StyledText {
        let vocab = database.listVocabulary()
        var tone = tone
        var spoken = rawText
        // From before the AI prompt style. Still works for whoever had the setting on.
        // The recognizer writes the colon as a mark or as the word.
        var limit = isPasteWaiting ? polishLimit : { _ in 35 }
        let promptStyle = database.listTones().first { $0.id == ToneProfile.promptID }
        if profile.structurePrompts, tone?.allowedFreedom != .exact, let promptStyle,
           let cue = rawText.firstMatch(of: /^\s*structure prompt(?:\s*:|\s+colon\b[:,.]?)\s*/.ignoresCase()) {
            tone = promptStyle
            spoken = String(rawText[cue.range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            limit = { _ in 30 }
        }
        var result = StyledText(style: tone, text: spoken)
        if tone?.allowedFreedom == .exact {
            result.skippedReason = "verbatim"
            return result
        }
        let destination = FormattingDestination(context)
        // Shield spoken triggers before formatting or vocabulary substitutions can change them.
        let rawShielded = TextPipeline.shieldSnippets(spoken, snippets: database.listSnippets())
        /// The words with their local formatting. An email gets its greeting and sign-off on lines of their own.
        /// What the service gets may still hold a "scratch that" which only the meaning can resolve. What is pasted without it may not.
        func formatted(for style: ToneProfile?, isForService: Bool = true) -> (text: String, structured: Bool) {
            TextPipeline.formattedPass(rawShielded.text, vocab: vocab, smart: profile.smartFormatting, isEmail: style?.baseID == "email",
                                       destination: destination, isForService: isForService)
        }
        let formatting = formatted(for: tone)
        let source = formatting.text, tokens = rawShielded.tokens
        result.text = TextPipeline.restoreSnippets(formatted(for: tone, isForService: false).text, tokens: tokens)
        // Without the AI prompt style, the cue works as it did before styles.
        let structurePrompt = profile.structurePrompts && promptStyle == nil && source.lowercased().hasPrefix("structure prompt:")
        if structurePrompt { limit = { _ in 30 } }
        if !structurePrompt, let reason = TextPipeline.shouldSkipPolish(source, tone: tone, structured: formatting.structured, vocab: vocab, isAsked: !isPasteWaiting) {
            result.skippedReason = reason
            return result
        }
        guard config.hasPolishKey else {
            // Cleanup is optional. A rewrite somebody chose is not, so say that it did not happen.
            result.skippedReason = tone?.rewrites == true ? StyleRefusal.unavailable.rawValue : "disabled"
            return result
        }

        /// The service's text, or why there is none and whether the next request would fail as well.
        /// `isInstead` is for light cleanup in place of a style, which must be as complete as the style's own answer.
        func ask(_ style: ToneProfile?, _ source: String, config: CloudConfig, within seconds: TimeInterval, isInstead: Bool = false)
            async throws -> (answer: PolishOutput?, reason: String?, isDown: Bool) {
            let hint = TextPipeline.vocabularyHint(
                vocab.filter { $0.deletedAt == nil && (
                    !TextPipeline.relevantVocabularyHint([$0], in: source + " " + (context?.surroundingText ?? "")).isEmpty
                    || TextPipeline.rawHasSoundAlike(of: $0, in: source)
                ) }
            )
            do {
                let polisher = self.polisher
                // The words are already known, so a slow service may not hold them back for long.
                let answer = try await BoundedSend.run(
                    timeout: seconds, timeoutCode: "timeout", timeoutMessage: "Cleanup took too long."
                ) {
                    try await polisher.polishDictation(text: source, tone: style, vocabularyHint: hint, context: context, structurePrompt: structurePrompt && !isInstead,
                                                       config: config, maxTokens: isPasteWaiting ? 4096 : 16384, isInstead: isInstead, within: seconds)
                }
                let isPartial = answer.isTruncated || style?.rewrites == true && !answer.isFinishedByClaude || isInstead && !answer.isFinished
                return (answer, isPartial ? "truncated" : nil, false)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                let reason = "polish_" + ((error as? CloudError)?.code ?? "failed")
                return (nil, reason, Self.pausing.contains(reason) || AnthropicPolisher.isAboutAccount(error))
            }
        }
        func fitted(_ text: String) -> String {
            let written = text.trimmingCharacters(in: .whitespacesAndNewlines)
            // The writing service may still add a line break that a one-line field would swallow.
            return destination == .singleLine ? FormattedDocument(layout: written).text(for: .singleLine) : written
        }

        // Somebody waits for a paste, so a rewrite leaves time for light cleanup in case Claude does not answer.
        let mayCleanUp = tone?.rewrites == true && isPasteWaiting
        let started = ContinuousClock.now, whole = limit(source)
        // After a failure Claude is passed over for a minute, so not every dictation waits for it to fail again.
        let paused = mayCleanUp ? claudePause.withLock { $0.until > started ? $0.reason : nil } : nil
        let (asked, missing, isDown) = if let paused { (PolishOutput?.none, String?.some(paused), true) } else { try await ask(tone, source, config: config, within: mayCleanUp ? whole * 0.6 : whole) }
        if tone?.rewrites == true, paused == nil {
            let until = isDown ? ContinuousClock.now + .seconds(60) : started
            claudePause.withLock { $0 = (until, missing ?? "") }
        }
        result.model = asked?.model
        result.durationMS = asked?.durationMS ?? 0
        guard let answer = asked, missing == nil else {
            result.skippedReason = missing
            // The style's own reason stays, so the person hears that it was not used.
            if mayCleanUp, let light = database.resolveTone(forBundleID: context?.bundleID, overrideToneID: ToneProfile.automaticID), !light.rewrites {
                // Laid out for the style that writes now.
                let plain = formatted(for: light)
                result.text = TextPipeline.restoreSnippets(formatted(for: light, isForService: false).text, tokens: tokens)
                // Nothing of a half rewrite is used.
                result.model = nil
                guard TextPipeline.shouldSkipPolish(plain.text, tone: light, structured: plain.structured, vocab: vocab, isAsked: !isPasteWaiting) == nil else { return result }
                var others = config
                others.anthropicKey = ""
                // Claude once more only when its answer was too long, or when there is nobody else.
                let isTooLong = asked?.isTruncated == true
                let (cleaned, failed, _) = try await ask(light, plain.text, config: !isTooLong && others.hasPolishKey ? others : config,
                                                         within: max(whole * 0.4, whole - Self.seconds(since: started)), isInstead: true)
                if let cleaned, failed == nil,
                   case let checked = Self.checked(cleaned.text, from: plain.text, tokens: tokens, style: light, structured: plain.structured, structurePrompt: false, vocab: vocab),
                   checked.objection == nil {
                    result.text = TextPipeline.restoreSnippets(fitted(checked.text), tokens: tokens)
                    result.model = cleaned.model
                    result.durationMS += cleaned.durationMS
                }
            }
            return result
        }
        let checked = Self.checked(answer.text, from: source, tokens: tokens, style: tone,
                                   structured: formatting.structured && !structurePrompt, structurePrompt: structurePrompt, vocab: vocab)
        result.written = TextPipeline.restoreSnippets(checked.text, tokens: tokens)
        if let reason = checked.objection {
            result.skippedReason = reason
            result.refusedByGuard = true
            return result
        }
        result.text = TextPipeline.restoreSnippets(fitted(checked.text), tokens: tokens)
        return result
    }

    private static func seconds(since start: ContinuousClock.Instant) -> TimeInterval {
        let time = start.duration(to: .now).components
        return Double(time.seconds) + Double(time.attoseconds) / 1e18
    }

    /// The text that may replace the spoken words, or why none may. When light cleanup got one number or one "not" wrong, that
    /// part goes back to what was said, and the rest of the cleanup stays.
    private static func checked(
        _ written: String, from source: String, tokens: [TextPipeline.ShieldToken], style: ToneProfile?,
        structured: Bool, structurePrompt: Bool, vocab: [VocabEntry]
    ) -> (text: String, objection: String?) {
        func objection(_ text: String) -> String? {
            Self.objection(to: text, from: source, tokens: tokens, style: style, structured: structured, structurePrompt: structurePrompt, vocab: vocab)
        }
        guard let reason = objection(written) else { return (written, nil) }
        guard style?.rewrites != true, let kept = TextPipeline.keepingSpokenParts(source: source, written: written, vocab: vocab), objection(kept) == nil else { return (written, reason) }
        return (kept, nil)
    }

    /// Why a style's text may not replace the spoken words, or nil when it may.
    private static func objection(
        to written: String, from source: String, tokens: [TextPipeline.ShieldToken], style: ToneProfile?,
        structured: Bool, structurePrompt: Bool, vocab: [VocabEntry]
    ) -> String? {
        // The service dropped, duplicated or invented a snippet placeholder.
        if !tokens.isEmpty, !TextPipeline.snippetTokensIntact(tokens, in: written) { return "snippet_token" }
        // It wrote dictionary names that were never said.
        if !TextPipeline.insertedVocabularyTerms(vocab, raw: source, output: written).isEmpty { return "inserted_terms" }
        if style?.rewrites == true { return StyleGuard.refusal(source: source, candidate: written, vocabulary: vocab)?.rawValue }
        if !TextPipeline.literalsIntact(source: source, candidate: written) { return "writing_literal" }
        if !TextPipeline.changedDoubts(source: source, written: written).isEmpty || TextPipeline.swapsPeople(source: source, written: written) { return StyleRefusal.meaning.rawValue }
        // Somebody's own style may ask for other names or days, as in a translation.
        if style?.hasOwnInstructions != true, case let changed = TextPipeline.changedMeaning(source: source, written: written, vocab: vocab), !changed.isEmpty {
            return (changed.contains(where: StyleGuard.isDay) ? StyleRefusal.date : .meaning).rawValue
        }
        // Automatic lists what was said as one, and a style the person wrote may ask for it. The other light ones never do.
        let mayAddLists = style.map { $0.isAutomatic || $0.hasOwnInstructions } ?? false
        let verdict = TextPipeline.evaluatePolish(source: source, candidate: written, structured: structured,
                                                  mayAddLists: mayAddLists || structurePrompt, allowExpansion: structurePrompt)
        return verdict.triggered ? verdict.reason : nil
    }

    /// Writes a saved dictation again in another style, from what was heard. Nothing is saved: the caller shows
    /// the result, or keeps it with `keep`. When the style is refused, the text is what the record says now.
    /// Styles for selected text go through `rewriteSelection`, whose result is reviewed first.
    public func restyle(itemID: String, styleID: String) async throws -> DictationPipelineResult {
        guard var item = database.historyItem(id: itemID), item.deletedAt == nil, !item.rawText.isEmpty,
              FlowRequestState.finished.contains(item.state), item.isSpoken,
              // Waiting for its delete, so its words go nowhere.
              !database.pendingDeleteIDs().contains(itemID),
              database.listTones().contains(where: { $0.id == styleID && $0.isForSpeaking }),
              let style = database.resolveTone(forBundleID: item.appBundleID, overrideToneID: styleID) else {
            throw CloudError(code: "bad_request", message: "This dictation cannot be written in another style.", retryable: false)
        }
        // The text around the field is long gone, so only the app's name is known.
        let context = FieldContext(appName: item.appName ?? "", bundleID: item.appBundleID ?? "")
        var profile = database.resolveWritingProfile(forBundleID: item.appBundleID)
        profile.structurePrompts = false
        let styled = try await write(item.rawText, in: style, context: context, profile: profile, config: vault.loadConfig(),
                                     isPasteWaiting: false)
        try Task.checkCancellation()
        // Also what was refused, so the style check can show it. `keep` never saves a refusal.
        styled.record(in: &item)
        if let refusal = styled.refusal {
            return DictationPipelineResult(item: item, text: item.deliveredText, rawText: item.rawText, polished: false,
                                           styleNotice: refusal.notice(style: style.name, rerun: true), refusal: refusal)
        }
        item.deliveredText = styled.text
        item.wordCount = styled.text.split(whereSeparator: \.isWhitespace).count
        item.updatedAt = Date()
        return DictationPipelineResult(item: item, text: styled.text, rawText: item.rawText,
                                       polished: styled.polished)
    }

    /// Saves what `restyle` wrote. Returns whether the note changed too: one edited by hand keeps the edits.
    @discardableResult
    public func keep(_ result: DictationPipelineResult) throws -> Bool {
        guard result.refusal == nil else { return false }
        let hasNote = try database.saveRestyled(result.item, title: makeNoteTitle(from:))
        triggerBackgroundSync()
        return hasNote
    }

    /// Whether a rewrite may be offered in place of selected text.
    private static func verdict(
        on answer: PolishOutput, selection: String, instruction: String, style: ToneProfile?, vocab: [VocabEntry], isShownFirst: Bool
    ) -> GuardVerdict {
        // Somebody's own words decide how long the result is: "summarize this in one sentence", "translate it".
        let mayGrow = style.map {
            $0.hasOwnInstructions || $0.allowedFreedom == .extend || ($0.allowedFreedom == .reshape && !["writing-organize", "action-bullets"].contains($0.id))
        } ?? true
        let verdict = TextPipeline.evaluateRewrite(selection: selection, instruction: instruction, output: answer.text,
                                                   truncated: answer.isTruncated, guard: mayGrow ? .expanding : .rewrite)
        guard verdict.ok, let style else { return verdict }
        // The rewrites from before styles keep the check they had where nobody sees the result first.
        let isPreset = WritingTransformPreset.allCases.contains { $0.spec.id == style.id }
        if isPreset, isShownFirst {
            guard let refusal = StyleGuard.refusal(source: selection, candidate: answer.text, vocabulary: vocab),
                  [.number, .name, .date, .link].contains(refusal) else { return verdict }
            return GuardVerdict(ok: false, reason: refusal.rawValue)
        }
        if isPreset,
           !TextPipeline.protectedWritingLiteralsIntact(source: selection, candidate: answer.text)
            || !TextPipeline.protectedValuesIntact(source: selection, candidate: answer.text) {
            return GuardVerdict(ok: false, reason: "writing_literal")
        }
        // A style someone wrote may be asked to change facts here ("translate this"), because the result is
        // reviewed before it replaces anything. A built-in style never is.
        if style.isForSpeaking, ToneProfile.original(id: style.id)?.instructions == style.instructions {
            // Light cleanup also leaves a "not", a quote and code as they are. So does a rewrite that nobody sees before it replaces the text.
            if !style.rewrites || !isShownFirst, !TextPipeline.protectedWritingLiteralsIntact(source: selection, candidate: answer.text) {
                return GuardVerdict(ok: false, reason: "writing_literal")
            }
            if let refusal = StyleGuard.refusal(source: selection, candidate: answer.text, vocabulary: vocab) {
                return GuardVerdict(ok: false, reason: refusal.rawValue)
            }
        }
        return verdict
    }

    /// What a spoken edit did to a number, a name, a day or a link that the instruction did not speak of. The text is replaced at
    /// once, so the person is told. "Change 3 to 4" is a normal request, and a summary leaves things out.
    static func sideEffect(selection: String, instruction: String, output: String, vocab: [VocabEntry]) -> String? {
        let said = selection + "\n" + instruction
        let isShorter = output.split(whereSeparator: \.isWhitespace).count * 10 < selection.split(whereSeparator: \.isWhitespace).count * 7
        let refusal = StyleGuard.refusal(source: said, candidate: output + "\n" + (isShorter ? said : instruction), vocabulary: vocab)
        guard let refusal, [.number, .name, .date, .link].contains(refusal) else { return nil }
        return "The edit \(refusal.happened). Check it."
    }

    /// Shared selection rewrite entry point. A rejected result always carries the original text. `isShownFirst` says that the
    /// person sees the result before it replaces anything, which allows a rewriting style more.
    public func rewriteSelection(
        selection: String,
        instruction: String = "",
        style: ToneProfile? = nil,
        source: AudioSourceKind = .macCommand,
        includeVocabularyHint: Bool = true,
        isShownFirst: Bool = false
    ) async throws -> CommandPipelineResult {
        try await processCommand(typedInstruction: instruction, selectionText: selection,
                                 style: style, source: source, includeVocabularyHint: includeVocabularyHint, isShownFirst: isShownFirst)
    }

    public func processCommand(
        requestID: String = UUID().uuidString.lowercased(),
        audioURL: URL? = nil,
        typedInstruction: String? = nil,
        selectionText: String,
        style: ToneProfile? = nil,
        context: FieldContext? = nil,
        source: AudioSourceKind = .macCommand,
        includeVocabularyHint: Bool = true,
        isShownFirst: Bool = false,
        activeStreamer: (any RealtimeTranscriptionStreamer)? = nil
    ) async throws -> CommandPipelineResult {
        defer { activeStreamer?.cancel() }
        try Task.checkCancellation()
        let started = ContinuousClock.now
        let config = vault.loadConfig()
        let vocab = database.listVocabulary()

        var item = HistoryItem(
            id: requestID,
            source: source,
            state: .saved,
            selectionOriginal: selectionText,
            appBundleID: context?.bundleID,
            appName: context?.appName
        )
        try database.savePipelineHistory(item)

        let instruction: String
        let polishOut: PolishOutput
        do {
            if let style {
                instruction = style.instructions
            } else if let typed = typedInstruction?.trimmingCharacters(in: .whitespacesAndNewlines), !typed.isEmpty {
                instruction = typed
            } else if let audioURL {
                let asr = try await transcribe(streamer: activeStreamer, audioURL: audioURL, durationMS: 0, config: config,
                                               source: source, isInstruction: true)
                // "Add a question mark" is the instruction, not a mark to type.
                instruction = TextPipeline.applyVocabulary(asr.text, entries: vocab)
                item.asrModel = asr.model
                item.asrMS = asr.durationMS
            } else {
                throw CloudError(code: "bad_request", message: "No command instruction provided.", retryable: false)
            }

            item.rawText = instruction
            item.state = .polishing
            item.updatedAt = Date()
            try database.savePipelineHistory(item)

            try Task.checkCancellation()
            polishOut = try await polisher.rewriteSelection(
                instruction: instruction,
                selection: selectionText,
                vocabularyHint: includeVocabularyHint
                    ? TextPipeline.relevantVocabularyHint(vocab, in: instruction + "\n" + selectionText)
                    : "",
                config: config,
                within: max(5, Self.commandTimeLimit - 2 - (.now - started) / .seconds(1))
            )
            try Task.checkCancellation()
        } catch {
            let failure = error as? CloudError
            item.state = .cancelled
            item.errorCode = failure?.code
            item.errorMessage = failure?.message
            item.updatedAt = Date()
            try? database.savePipelineHistory(item)
            throw error
        }

        let verdict = Self.verdict(on: polishOut, selection: selectionText, instruction: instruction, style: style, vocab: vocab, isShownFirst: isShownFirst)
        let unchanged = TextPipeline.isUnchanged(selection: selectionText, output: polishOut.text)

        item.polishedText = polishOut.text
        item.polishModel = polishOut.model
        item.polishMS = polishOut.durationMS
        if verdict.ok {
            item.deliveredText = polishOut.text
            item.wordCount = polishOut.text.split(whereSeparator: { $0.isWhitespace }).count
            item.state = .delivered
        } else {
            item.state = .cancelled
            item.errorCode = verdict.reason
            item.errorMessage = verdict.message
        }
        item.updatedAt = Date()
        try database.savePipelineHistory(item)

        if verdict.ok { syncAfterDictation() }
        return CommandPipelineResult(item: item, rewrittenText: verdict.ok ? polishOut.text : selectionText,
                                     verdict: verdict, unchanged: verdict.ok ? unchanged : true,
                                     notice: style == nil && verdict.ok ? Self.sideEffect(selection: selectionText, instruction: instruction, output: polishOut.text, vocab: vocab) : nil)
    }

    /// Safe to call from the app and the keyboard for the same item. Whoever comes second gets the
    /// words the first one stored. A finished dictation without its distant voices is written again with them.
    /// `savesNote` is false for a voice note whose words go into another note.
    public func retryFailedItem(id: String, savesNote: Bool = true) async throws -> DictationPipelineResult {
        let stored = database.historyItem(id: id)
        if let stored, stored.canRetryWithEveryVoice { return try await addEveryVoice(to: stored) }
        if let stored, stored.deletedAt == nil, FlowRequestState.finished.contains(stored.state) {
            return DictationPipelineResult(stored: stored, styles: database.listTones())
        }
        guard let item = stored, item.canRetry || (item.deletedAt == nil && FlowRequestState.inProgress.contains(item.state)),
              let rel = item.audioRelPath else {
            throw CloudError(code: "audio_invalid", message: "No saved audio found for this item.", retryable: false)
        }
        let audioURL = database.recordingsDirectory.appendingPathComponent(rel)
        return try await processRecording(
            requestID: item.id,
            audioURL: audioURL,
            source: item.source,
            durationMS: item.durationMS,
            context: FieldContext(appName: item.appName ?? "", bundleID: item.appBundleID ?? ""),
            toneOverrideID: item.toneID,
            saveToNotes: savesNote && (item.source == .macNote || item.source == .iPhoneNote),
            activeStreamer: nil,
            askedAgain: true
        )
    }

    /// Transcribes the saved recording, which nothing was taken out of, and saves that text in its place.
    private func addEveryVoice(to stored: HistoryItem) async throws -> DictationPipelineResult {
        guard let rel = stored.audioRelPath, !database.pendingDeleteIDs().contains(stored.id) else {
            throw CloudError(code: "audio_invalid", message: "No saved audio found for this item.", retryable: false)
        }
        let config = vault.loadConfig()
        let heard = try await transcribeSavedAudio(database.recordingsDirectory.appendingPathComponent(rel), config: config)
        let styled = try await write(
            heard.text, in: database.resolveTone(forBundleID: stored.appBundleID, overrideToneID: stored.toneID),
            context: FieldContext(appName: stored.appName ?? "", bundleID: stored.appBundleID ?? ""),
            profile: database.resolveWritingProfile(forBundleID: stored.appBundleID), config: config, isPasteWaiting: false
        )
        try Task.checkCancellation()
        var item = stored
        item.rawText = heard.text
        item.asrModel = heard.model
        item.asrMS = heard.durationMS
        styled.record(in: &item)
        item.deliveredText = styled.text
        item.wordCount = styled.text.split(whereSeparator: \.isWhitespace).count
        item.updatedAt = Date()
        let hasNote: Bool
        do {
            hasNote = try database.saveRestyled(item, replacing: stored, title: makeNoteTitle(from:))
        } catch is CancellationError {
            // Rewritten here or on another device while the service was listening. That text stays.
            throw CloudError(code: "bad_request", message: "This dictation was changed meanwhile. Try again.", retryable: true)
        }
        triggerBackgroundSync()
        var notice = styled.refusal?.notice(style: styled.style?.name ?? "Cleanup")
        if !hasNote, database.listNotes().contains(where: { $0.id == item.id }) {
            notice = "This note keeps its text. Every voice is under Original."
        }
        return DictationPipelineResult(item: item, text: styled.text, rawText: heard.text, polished: styled.polished,
                                       styleNotice: notice, refusal: styled.refusal)
    }

    /// Failed items worth sending again by themselves: a temporary cause, at most three tries this
    /// launch, and a growing wait between them. Permanent failures wait for a tap on Retry.
    /// With `id` only that one, by the same rules.
    public func automaticRetryItems(only id: String? = nil, limit: Int = 10, now: Date = Date()) -> [HistoryItem] {
        let temporary: Set<String> = [
            "network_unreachable", "provider_unavailable", "rate_limited", "invalid_response",
            "stream_failed", "stream_incomplete", "stream_unavailable", "interrupted", "storage_failed"
        ]
        // A recording found without its record may be a keyboard dictation or a Quick Note. When those use different
        // styles, it waits for a tap instead of being sent in the wrong one.
        let isUnclear = database.defaultStyleID(for: .keyboard) != database.defaultStyleID(for: .notes)
        // The other device may still have its text or know that it was deleted, so the first sync goes before it.
        // That time has no fractions of a second.
        let waitsForSync = lastSync < started.addingTimeInterval(-1) && vault.loadConfig().hasSyncConfig
        let items = database.listRetryableHistory(limit: 50).filter { id == nil || $0.id == id }.filter {
            temporary.contains($0.errorCode ?? "") && !(waitsForSync && $0.updatedAt == FlowDatabase.foundRecordingTime)
                && !(isUnclear && $0.errorMessage == FlowDatabase.interruptedMessage && $0.source == .iPhoneKeyboard && $0.toneID == nil)
        }
        return Array(retryLog.withLock { log in
            items.filter { item in
                let entry = log[item.id] ?? (0, .distantPast)
                guard entry.count < 3, now >= entry.next else { return false }
                return true
            }.prefix(limit).map { item in
                let count = (log[item.id]?.count ?? 0) + 1
                log[item.id] = (count, now.addingTimeInterval(60 * pow(5, Double(count - 1))))
                return item
            }
        })
    }

    // MARK: - Retention

    /// Deletes audio and history past their limits, at launch and then once a day. Returns whether it ran.
    @discardableResult
    public func sweepIfDue(now: Date = Date()) -> Bool {
        guard now.timeIntervalSince(lastSweep.withLock { $0 }) >= 86400 else { return false }
        // A sweep that fails is tried again at the next check.
        guard (try? database.runRetentionSweep()) != nil else { return false }
        lastSweep.withLock { $0 = now }
        return true
    }

    /// Keeps the daily sweep running in an app that stays open for weeks. A check that comes while
    /// something is being recorded waits for the next one.
    @MainActor
    public func sweepDaily(checkEvery interval: Duration = .seconds(3600), now: @escaping @Sendable () -> Date = { Date() },
                           whenIdle isIdle: @escaping @MainActor () -> Bool) -> Task<Void, Never> {
        Task { @MainActor [weak self] in
            while true {
                // This clock also runs while the device sleeps, so an overdue check comes on wake.
                do { try await Task.sleep(for: interval, clock: .continuous) } catch { return }
                guard let self else { return }
                if isIdle() { sweepIfDue(now: now()) }
            }
        }
    }

    // MARK: - Sync

    /// The reason the last background sync failed, or nil when it worked.
    public var lastSyncError: String? { syncStatus.withLock { $0.error } }

    public var isSyncing: Bool { syncStatus.withLock { $0.running > 0 } }

    /// iOS is about to suspend the app in the middle of a sync, so the next return tries again at once.
    public func syncWasCutOff() { syncStatus.withLock { $0.attempted = .distantPast } }

    /// Sync when an app comes to the front, but not on every glance at it.
    public func syncIfStale(after interval: TimeInterval = 60) {
        guard Date().timeIntervalSince(syncStatus.withLock { $0.attempted }) >= interval else { return }
        triggerBackgroundSync()
    }

    /// Every sync sends the whole library, so dictations do not each start one. The first goes out at once and the ones
    /// that follow share the next, five minutes later. Everything is in the database already: a sync that never comes,
    /// because the app or the keyboard was closed, is made up for by the next one. An edit or a deletion does not wait.
    private func syncAfterDictation() {
        guard vault.loadConfig().hasSyncConfig else { return }
        // The time in the database is shared by the app and its keyboard. The other is for a sync that did not work.
        let last = max(lastSync, syncStatus.withLock { $0.attempted })
        let wait = min(dictationSyncGap, dictationSyncGap - Date().timeIntervalSince(last))
        guard wait > 0 else { return triggerBackgroundSync() }
        sync(in: wait)
    }

    /// The dictations of a sync that failed wait for another one. The wait doubles each time, up to an hour, because a
    /// key that was withdrawn does not come back. A new dictation does not wait for that.
    private func trySyncAgain() {
        guard database.hasDictation(since: lastSync) else { return }
        let failures = syncStatus.withLock {
            // Several edits in a row without a network are one failure.
            if abs(Date().timeIntervalSince($0.counted)) >= dictationSyncGap {
                $0.failures += 1
                $0.counted = Date()
            }
            return $0.failures
        }
        sync(in: min(max(3600, dictationSyncGap), dictationSyncGap * pow(2, Double(min(failures, 12) - 1))), unlessWaiting: true)
    }

    private func sync(in wait: TimeInterval, unlessWaiting: Bool = false) {
        waitingSync.withLock { waiting in
            // One that a dictation asked for in the meantime comes sooner.
            if unlessWaiting, waiting != nil { return }
            waiting?.cancel()
            waiting = Task.detached(priority: .utility) { [weak self] in
                do { try await Task.sleep(for: .seconds(wait), clock: .continuous) } catch { return }
                self?.sendWaitingSync()
            }
        }
    }

    /// Sends what waits for the shared sync now, because the app is about to be suspended.
    public func sendWaitingSync() {
        let waited = waitingSync.withLock { waiting in
            defer { waiting = nil }
            waiting?.cancel()
            return waiting != nil
        }
        // The app or the keyboard may have sent it in the meantime.
        if waited, database.hasDictation(since: lastSync) { triggerBackgroundSync() }
    }

    /// iOS closes a keyboard without notice, and a waiting sync with it. Call this when the keyboard opens.
    @discardableResult
    public func syncUnsentDictations() -> Task<Void, Never> {
        Task.detached(priority: .utility) { [weak self] in
            guard let self, database.hasDictation(since: lastSync) else { return }
            syncAfterDictation()
        }
    }

    private var lastSync: Date {
        let stored = database.getSetting("last_sync_at").flatMap { ISO8601DateFormatter().date(from: $0) } ?? .distantPast
        // A time in the future was written before the clock was set back, and would hide every new dictation.
        return stored > Date() ? .distantPast : stored
    }

    public func triggerBackgroundSync() {
        let config = vault.loadConfig()
        guard config.hasSyncConfig else { return }
        // This one takes the waiting dictations along.
        waitingSync.withLock { waiting in
            waiting?.cancel()
            waiting = nil
        }
        let db = self.database
        let syncClient = self.sync
        let gate = self.syncGate
        let status = self.syncStatus
        status.withLock {
            $0.attempted = Date()
            $0.running += 1
        }
        Task.detached(priority: .utility) { [weak self] in
            await gate.schedule { [weak self] in
                do {
                    _ = try await syncClient.syncNow(database: db, config: config)
                    status.withLock {
                        $0.error = nil
                        $0.failures = 0
                    }
                } catch {
                    status.withLock { $0.error = error.localizedDescription }
                    self?.trySyncAgain()
                }
                await MainActor.run { NotificationCenter.default.post(name: Self.syncDidFinish, object: nil) }
            }
            let isLast = status.withLock {
                $0.running -= 1
                return $0.running == 0
            }
            if isLast { await MainActor.run { NotificationCenter.default.post(name: Self.syncsDidEnd, object: nil) } }
        }
    }

    // MARK: - Helpers

    private static func transcriptionContext(_ context: FieldContext?) -> String {
        [context?.appName, context?.windowTitle, context?.surroundingText]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " | ")
    }

    /// Transcribe a meeting chunk without creating dictation history or applying polish.
    public func transcribeMeetingChunk(audioURL: URL) async throws -> String {
        // The last part of a meeting cut off by a crash has an unfinished header.
        _ = WAVRepair.repairIfUnfinished(audioURL)
        return try await meetingTranscriptionResult {
            try await self.transcribeSavedAudio(audioURL, config: self.vault.loadConfig()).text
        }
    }

    /// The words of a spoken command for the Mac. They are returned and kept nowhere: no history row, no cleanup.
    public func transcribeSpokenCommand(
        audioURL: URL, durationMS: Int, streamer: (any RealtimeTranscriptionStreamer)?
    ) async throws -> String {
        defer { streamer?.cancel() }
        return try await transcribe(streamer: streamer, audioURL: audioURL, durationMS: durationMS, config: vault.loadConfig(),
                                    source: .macCommand, isInstruction: true).text
    }

    private func transcribeSavedAudio(
        _ audioURL: URL,
        config: CloudConfig,
        silence: TimeInterval = 30,
        deadline: ContinuousClock.Instant? = nil
    ) async throws -> TranscriptionResult {
        try Task.checkCancellation()
        let uploadURL = await compressIfLarge(url: audioURL)
        defer { if uploadURL != audioURL { try? FileManager.default.removeItem(at: uploadURL) } }
        do {
            return try await transcriber.transcribeWithConfig(audioURL: uploadURL, config: config, silence: silence, deadline: deadline)
        } catch let error as CloudError {
            #if os(iOS)
            // The recording itself is not the problem, so the iPhone may still know the words.
            if config.offlineReady, !["no_speech", "audio_invalid"].contains(error.code),
               let local = try? await OfflineEnglish.transcribe(audioURL) { return local }
            try Task.checkCancellation()
            #endif
            throw error
        }
    }

    func persistAudioToDatabaseFolder(requestID: String, sourceURL: URL) throws -> String {
        let ext = sourceURL.pathExtension.isEmpty ? "wav" : sourceURL.pathExtension.lowercased()
        let filename = "\(requestID).\(ext)"
        let dest = database.recordingsDirectory.appendingPathComponent(filename)
        if Self.isSameFile(sourceURL, dest) {
            database.hardenFile(sourceURL)
            return sourceURL.lastPathComponent
        }
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.copyItem(at: sourceURL, to: dest)
        database.hardenFile(dest)
        return filename
    }

    private static func isSameFile(_ a: URL, _ b: URL) -> Bool {
        if a.standardizedFileURL == b.standardizedFileURL {
            return true
        }
        guard let aID = try? a.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier as? NSObject,
              let bID = try? b.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier as? NSObject else {
            return false
        }
        return aID.isEqual(bID)
    }

    private func makeNoteTitle(from text: String) -> String {
        let firstLine = text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? text
        let words = firstLine.split(whereSeparator: { $0.isWhitespace }).prefix(7)
        let title = words.joined(separator: " ")
        return title.isEmpty ? "Voice Note" : title
    }

    private func compressIfLarge(url: URL) async -> URL {
        #if canImport(AVFoundation)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        guard size > 6 * 1024 * 1024, url.pathExtension.lowercased() == "wav" else {
            return url
        }
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("pf-\(UUID().uuidString).m4a")
        let asset = AVURLAsset(url: url)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            return url
        }
        do {
            try await session.export(to: outURL, as: .m4a)
            return outURL
        } catch {
            try? FileManager.default.removeItem(at: outURL)
            return url
        }
        #else
        return url
        #endif
    }
}

func meetingTranscriptionResult(_ operation: () async throws -> String) async throws -> String {
    do { return try await operation() }
    catch let error as CloudError where error.code == "no_speech" { return "" }
}

private actor SyncGate {
    private var inFlight = false
    private var pendingRerun = false

    func schedule(_ operation: @Sendable () async -> Void) async {
        if inFlight {
            pendingRerun = true
            return
        }
        inFlight = true
        defer { inFlight = false }
        repeat {
            pendingRerun = false
            await operation()
        } while pendingRerun
    }
}
