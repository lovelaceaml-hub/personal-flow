import Foundation
#if canImport(AVFoundation)
@preconcurrency import AVFoundation
#endif

public struct DictationPipelineResult: Sendable, Equatable {
    public let item: HistoryItem
    public let text: String
    public let rawText: String
    public let polished: Bool
    public let usedFallbackProvider: Bool

    public init(item: HistoryItem, text: String, rawText: String, polished: Bool, usedFallbackProvider: Bool) {
        self.item = item
        self.text = text
        self.rawText = rawText
        self.polished = polished
        self.usedFallbackProvider = usedFallbackProvider
    }
}

public struct CommandPipelineResult: Sendable, Equatable {
    public let item: HistoryItem
    public let rewrittenText: String
    public let verdict: GuardVerdict
    public let unchanged: Bool

    public init(item: HistoryItem, rewrittenText: String, verdict: GuardVerdict, unchanged: Bool) {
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

    public init(
        database: FlowDatabase,
        vault: KeychainVault = KeychainVault(),
        transport: CloudHTTPTransport = URLSessionCloudTransport()
    ) {
        self.database = database
        self.vault = vault
        self.transcriber = OpenAITranscriber(transport: transport)
        self.polisher = AnthropicPolisher(transport: transport)
        self.sync = EncryptedGistSync(transport: transport)
    }

    public func startStreamingSession(
        context: FieldContext? = nil,
        onPartialTranscript: (@Sendable (String) -> Void)? = nil
    ) -> (any RealtimeTranscriptionStreamer)? {
        let config = vault.loadConfig()
        Task { await polisher.prewarm(config: config) }
        guard config.realtimeStreamingEnabled else { return nil }

        // Boost the dictionary terms the field already mentions, plus starred and taught terms
        // (TextPipeline.recognitionBoostHint). Boosting the whole dictionary before any speech
        // is heard lets the model hear names that were never said.
        let vocab = database.listVocabulary()
        let contextText = [context?.appName, context?.windowTitle, context?.surroundingText]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " | ")
        let vocabHint = TextPipeline.recognitionBoostHint(vocab, in: contextText)

        if config.hasDeepgramKey {
            let streamer = DeepgramRealtimeStreamer(
                apiKey: config.deepgramKey,
                model: "nova-3",
                vocabularyHint: vocabHint,
                onPartialTranscript: onPartialTranscript
            )
            Task { await streamer.start() }
            return streamer
        }

        guard config.hasASRKey else { return nil }
        let contextHint = [context?.appName, context?.windowTitle, context?.surroundingText]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " | ")

        let streamer = OpenAIRealtimeStreamer(
            apiKey: config.openAIKey,
            model: config.openAIASRModel,
            vocabularyHint: "",
            contextHint: contextHint,
            onPartialTranscript: onPartialTranscript
        )
        Task { await streamer.start() }
        return streamer
    }

    /// OpenAI's live stream transcribes each pause-to-pause piece on its own, so words at the
    /// cuts and quiet words the voice detector skips go missing (device history, 2026-11-30).
    /// After a live OpenAI stream, the whole recording is transcribed once more in one piece and
    /// that text is used, unless it fails, takes too long, or comes back shorter than the live
    /// text (a sign it lost something itself). No prompt is sent: a prompted transcriber can
    /// write the prompt back as speech. Deepgram streams keep one session and are used as is.
    func fullRecordingPass(
        live: TranscriptionResult,
        audioURL: URL,
        durationMS: Int,
        config: CloudConfig,
        timeout: TimeInterval = 12
    ) async -> TranscriptionResult {
        guard live.model.contains("realtime"), config.hasASRKey, durationMS >= 1500 else { return live }
        let started = Date()
        let box = FullPassBox()
        let transcriber = self.transcriber
        let model = config.openAIASRModel
        let key = config.openAIKey
        do {
            try await BoundedSend.run(timeout: timeout, timeoutMessage: "full-recording pass timed out") {
                let uploadURL = await self.compressIfLarge(url: audioURL)
                defer { if uploadURL != audioURL { try? FileManager.default.removeItem(at: uploadURL) } }
                let res = try await transcriber.transcribe(audioURL: uploadURL, apiKey: key, model: model)
                box.set(res)
            }
        } catch {
            return live
        }
        guard let full = box.get() else { return live }
        return Self.preferFullPass(live: live, full: full, extraMS: Int(Date().timeIntervalSince(started) * 1000))
    }

    /// The full pass wins unless it has fewer words than the live text.
    static func preferFullPass(live: TranscriptionResult, full: TranscriptionResult, extraMS: Int) -> TranscriptionResult {
        func words(_ s: String) -> Int { s.split(whereSeparator: { $0.isWhitespace }).count }
        let fullText = full.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fullText.isEmpty, words(fullText) >= words(live.text) else { return live }
        return TranscriptionResult(
            text: fullText,
            model: full.model + "+fullpass",
            durationMS: live.durationMS + extraMS,
            confidence: full.confidence
        )
    }

    /// Ends a cancelled dictation before any more paid work, marking its history row cancelled.
    private func stopIfCancelled(_ item: inout HistoryItem) throws {
        guard Task.isCancelled else { return }
        item.state = .cancelled
        item.updatedAt = Date()
        try? database.upsertHistory(item)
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
        let config = vault.loadConfig()
        let relPath = try persistAudioToDatabaseFolder(requestID: requestID, sourceURL: audioURL)
        let persistedURL = database.recordingsDirectory.appendingPathComponent(relPath)

        let tone = database.resolveTone(forBundleID: context?.bundleID, overrideToneID: toneOverrideID)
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
        try database.upsertHistory(item)

        let vocab = database.listVocabulary()
        let snippets = database.listSnippets()
        let contextHint = [context?.appName, context?.windowTitle, context?.surroundingText]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " | ")

        let asrResult: TranscriptionResult
        do {
            if let activeStreamer {
                do {
                    let live = try await activeStreamer.finish()
                    try stopIfCancelled(&item)
                    asrResult = await fullRecordingPass(
                        live: live, audioURL: persistedURL, durationMS: durationMS, config: config
                    )
                } catch let streamErr as CloudError where streamErr.code != "no_speech" {
                    // The live stream heard nothing: trust it. Re-sending silence to a REST
                    // transcriber with a vocabulary prompt makes it invent a sentence.
                    // A cancelled dictation must not spend a paid REST transcription.
                    try stopIfCancelled(&item)
                    let uploadURL = await compressIfLarge(url: persistedURL)
                    defer {
                        if uploadURL != persistedURL {
                            try? FileManager.default.removeItem(at: uploadURL)
                        }
                    }
                    asrResult = try await transcriber.transcribeWithConfig(
                        audioURL: uploadURL,
                        config: config,
                        vocabularyHint: "",
                        contextHint: contextHint
                    )
                }
            } else {
                let uploadURL = await compressIfLarge(url: persistedURL)
                defer {
                    if uploadURL != persistedURL {
                        try? FileManager.default.removeItem(at: uploadURL)
                    }
                }
                asrResult = try await transcriber.transcribeWithConfig(
                    audioURL: uploadURL,
                    config: config,
                    vocabularyHint: "",
                    contextHint: contextHint
                )
            }
        } catch let cloudErr as CloudError {
            item.state = cloudErr.retryable ? .failedRetryable : .cancelled
            item.errorCode = cloudErr.code
            item.errorMessage = cloudErr.message
            item.updatedAt = Date()
            try? database.upsertHistory(item)
            throw cloudErr
        } catch is CancellationError {
            item.state = .cancelled
            item.updatedAt = Date()
            try? database.upsertHistory(item)
            throw CancellationError()
        }

        item.rawText = asrResult.text
        item.asrModel = asrResult.model
        item.asrMS = asrResult.durationMS
        item.state = .polishing
        item.updatedAt = Date()
        try? database.upsertHistory(item)

        // Cancelled while transcribing: no polish call (a paid request) and no pasted result.
        try stopIfCancelled(&item)

        let deterministic = TextPipeline.deterministicPass(asrResult.text, vocab: vocab)
        let shielded = TextPipeline.shieldSnippets(deterministic, snippets: snippets)

        var finalText = TextPipeline.restoreSnippets(shielded.text, tokens: shielded.tokens)
        var polished = false
        var usedFallbackProvider = false

        if let skipReason = TextPipeline.shouldSkipPolish(shielded.text, tone: tone) {
            item.polishSkippedReason = skipReason
        } else if config.hasPolishKey {
            do {
                let polishOut = try await polisher.polishDictation(
                    text: shielded.text,
                    tone: tone,
                    vocabularyHint: TextPipeline.vocabularyHint(
                        vocab.filter { $0.deletedAt == nil && (
                            !TextPipeline.relevantVocabularyHint([$0], in: shielded.text + " " + (context?.surroundingText ?? "")).isEmpty
                            || TextPipeline.rawHasSoundAlike(of: $0, in: shielded.text)
                        ) }
                    ),
                    context: context,
                    config: config
                )
                if polishOut.isTruncated {
                    item.polishModel = polishOut.model
                    item.polishMS = polishOut.durationMS
                    item.polishSkippedReason = "truncated"
                } else if !shielded.tokens.isEmpty && !TextPipeline.snippetTokensIntact(shielded.tokens, in: polishOut.text) {
                    // The model dropped, duplicated or invented a snippet placeholder. finalText keeps the
                    // deterministic text, which already has each verbatim expansion restored.
                    item.polishModel = polishOut.model
                    item.polishMS = polishOut.durationMS
                    item.semanticGuardTriggered = true
                    item.polishSkippedReason = "snippet_token"
                } else if !TextPipeline.insertedVocabularyTerms(vocab, raw: shielded.text, output: polishOut.text).isEmpty {
                    // The model wrote dictionary names that were never said. Paste what was said.
                    item.polishedText = TextPipeline.restoreSnippets(polishOut.text, tokens: shielded.tokens)
                    item.polishModel = polishOut.model
                    item.polishMS = polishOut.durationMS
                    item.semanticGuardTriggered = true
                    item.polishSkippedReason = "inserted_terms"
                } else {
                    let guardRes = TextPipeline.evaluateSemanticInvariant(
                        rawDeterministic: shielded.text,
                        polishedCandidate: polishOut.text
                    )
                    finalText = TextPipeline.restoreSnippets(guardRes.safeText, tokens: shielded.tokens)
                    item.polishedText = TextPipeline.restoreSnippets(polishOut.text, tokens: shielded.tokens)
                    item.polishModel = polishOut.model
                    item.polishMS = polishOut.durationMS
                    item.semanticGuardTriggered = guardRes.triggered
                    if guardRes.triggered {
                        item.polishSkippedReason = guardRes.reason
                    }
                    polished = !guardRes.triggered
                    usedFallbackProvider = polishOut.usedFallbackProvider
                }
            } catch {
                item.polishSkippedReason = "worker_error"
            }
        } else {
            item.polishSkippedReason = "disabled"
        }

        if item.polishedText.isEmpty {
            item.polishedText = finalText
        }
        item.deliveredText = finalText
        item.wordCount = finalText.split(whereSeparator: { $0.isWhitespace }).count
        item.state = saveToNotes ? .savedToNotes : .delivered
        item.errorCode = nil
        item.errorMessage = nil
        item.updatedAt = Date()
        try database.upsertHistory(item)

        if saveToNotes {
            let noteTitle = makeNoteTitle(from: finalText)
            try? database.upsertNote(QuickNote(id: requestID, title: noteTitle, body: finalText))
        }

        triggerBackgroundSync()
        return DictationPipelineResult(
            item: item,
            text: finalText,
            rawText: asrResult.text,
            polished: polished,
            usedFallbackProvider: usedFallbackProvider
        )
    }

    public func processCommand(
        requestID: String = UUID().uuidString.lowercased(),
        audioURL: URL? = nil,
        typedInstruction: String? = nil,
        selectionText: String,
        transform: TransformSpec? = nil,
        context: FieldContext? = nil,
        activeStreamer: (any RealtimeTranscriptionStreamer)? = nil
    ) async throws -> CommandPipelineResult {
        let config = vault.loadConfig()
        let vocab = database.listVocabulary()

        var item = HistoryItem(
            id: requestID,
            source: .macCommand,
            state: .saved,
            selectionOriginal: selectionText,
            appBundleID: context?.bundleID,
            appName: context?.appName
        )
        try database.upsertHistory(item)

        let instruction: String
        if let transform {
            instruction = transform.instruction
        } else if let typed = typedInstruction?.trimmingCharacters(in: .whitespacesAndNewlines), !typed.isEmpty {
            instruction = typed
        } else if let audioURL {
            let asr: TranscriptionResult
            if let activeStreamer {
                do {
                    asr = try await activeStreamer.finish()
                } catch {
                    asr = try await transcriber.transcribeWithConfig(
                        audioURL: audioURL,
                        config: config,
                        vocabularyHint: ""
                    )
                }
            } else {
                asr = try await transcriber.transcribeWithConfig(
                    audioURL: audioURL,
                    config: config,
                    vocabularyHint: ""
                )
            }
            instruction = TextPipeline.deterministicPass(asr.text, vocab: vocab)
            item.asrModel = asr.model
            item.asrMS = asr.durationMS
        } else {
            throw CloudError(code: "bad_request", message: "No command instruction provided.", retryable: false)
        }

        item.rawText = instruction
        item.state = .polishing
        item.updatedAt = Date()
        try? database.upsertHistory(item)

        let polishOut = try await polisher.rewriteSelection(
            instruction: instruction,
            selection: selectionText,
            vocabularyHint: TextPipeline.relevantVocabularyHint(vocab, in: instruction + "\n" + selectionText),
            config: config
        )

        let policy: GuardPolicy = (transform?.isExpanding == true) ? .expanding : .rewrite
        let verdict = TextPipeline.evaluateRewrite(
            selection: selectionText,
            instruction: instruction,
            output: polishOut.text,
            truncated: polishOut.isTruncated,
            guard: policy
        )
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
        try database.upsertHistory(item)

        if verdict.ok { triggerBackgroundSync() }
        return CommandPipelineResult(item: item, rewrittenText: polishOut.text, verdict: verdict, unchanged: unchanged)
    }

    public func retryFailedItem(id: String) async throws -> DictationPipelineResult {
        guard let item = database.historyItem(id: id),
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
            saveToNotes: item.source == .macNote || item.source == .iPhoneNote
        )
    }

    public func triggerBackgroundSync() {
        let config = vault.loadConfig()
        guard config.hasSyncConfig else { return }
        let db = self.database
        let syncClient = self.sync
        let gate = self.syncGate
        Task.detached(priority: .utility) {
            await gate.schedule {
                _ = try? await syncClient.syncNow(database: db, config: config)
            }
        }
    }

    // MARK: - Helpers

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
            return url
        }
        #else
        return url
        #endif
    }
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

/// Carries the full-pass result out of the bounded task.
private final class FullPassBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: TranscriptionResult?
    func set(_ v: TranscriptionResult) { lock.withLock { value = v } }
    func get() -> TranscriptionResult? { lock.withLock { value } }
}
