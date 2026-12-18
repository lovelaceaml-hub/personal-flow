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
    private let activeRetries = OSAllocatedUnfairLock(initialState: Set<String>())

    public init(
        database: FlowDatabase,
        vault: KeychainVault = KeychainVault(),
        transport: CloudHTTPTransport = URLSessionCloudTransport()
    ) {
        self.database = database
        self.vault = vault
        #if os(iOS)
        let service: any CloudHTTPTransport = transport is URLSessionCloudTransport
            ? FamilyTransport(vault: vault) : transport
        #else
        let service = transport
        #endif
        self.transcriber = OpenAITranscriber(transport: service)
        self.polisher = AnthropicPolisher(transport: service)
        self.sync = EncryptedGistSync(transport: transport)
    }

    public func startStreamingSession(
        context: FieldContext? = nil,
        onPartialTranscript: (@Sendable (String) -> Void)? = nil
    ) -> (any RealtimeTranscriptionStreamer)? {
        let config = vault.loadConfig()
        if config.family == nil { Task { await polisher.prewarm(config: config) } }
        guard config.realtimeStreamingEnabled else { return nil }

        // Boost the dictionary terms the field already mentions, plus starred and taught terms
        // (TextPipeline.recognitionBoostHint). Boosting the whole dictionary before any speech
        // is heard lets the model hear names that were never said.
        let vocab = database.listVocabulary()
        let contextText = Self.transcriptionContext(context)
        let vocabHint = TextPipeline.recognitionBoostHint(vocab, in: contextText)

        if config.hasDeepgramKey {
            let sockets: any RealtimeWebSocketFactory
            if let family = config.family {
                sockets = FamilySocketFactory(connection: family)
            } else {
                sockets = URLSessionRealtimeWebSocketFactory()
            }
            let streamer = DeepgramRealtimeStreamer(
                apiKey: config.deepgramKey,
                model: "nova-3",
                vocabularyHint: vocabHint,
                factory: sockets,
                onPartialTranscript: onPartialTranscript
            )
            Task { await streamer.start() }
            return streamer
        }

        guard config.hasASRKey else { return nil }
        let streamer = OpenAIRealtimeStreamer(
            apiKey: config.openAIKey,
            model: config.openAIASRModel,
            contextHint: contextText,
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
    private func fullRecordingPass(
        live: TranscriptionResult,
        audioURL: URL,
        durationMS: Int,
        config: CloudConfig,
        timeout: TimeInterval = 12
    ) async -> TranscriptionResult {
        guard config.hasASRKey, durationMS >= 1500 else { return live }
        let started = Date()
        let transcriber = self.transcriber
        let model = config.openAIFileASRModel
        let key = config.openAIKey
        do {
            let full = try await BoundedSend.run(timeout: timeout, timeoutMessage: "full-recording pass timed out") {
                let uploadURL = await self.compressIfLarge(url: audioURL)
                defer { if uploadURL != audioURL { try? FileManager.default.removeItem(at: uploadURL) } }
                return try await transcriber.transcribe(audioURL: uploadURL, apiKey: key, model: model)
            }
            return Self.preferFullPass(live: live, full: full, extraMS: Int(Date().timeIntervalSince(started) * 1000))
        } catch {
            return live
        }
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

    private func markCancelled(_ item: inout HistoryItem) {
        item.state = .cancelled
        item.updatedAt = Date()
        try? database.savePipelineHistory(item)
    }

    private func stopIfCancelled(_ item: inout HistoryItem) throws {
        guard Task.isCancelled else { return }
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
        defer { activeStreamer?.cancel() }
        try Task.checkCancellation()
        let config = vault.loadConfig()
        let relPath = try persistAudioToDatabaseFolder(requestID: requestID, sourceURL: audioURL)
        let persistedURL = database.recordingsDirectory.appendingPathComponent(relPath)

        let tone = database.resolveTone(forBundleID: context?.bundleID, overrideToneID: toneOverrideID)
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
        try database.savePipelineHistory(item)

        let vocab = database.listVocabulary()
        let snippets = database.listSnippets()
        let contextHint = Self.transcriptionContext(context)

        let asrResult: TranscriptionResult
        do {
            if let activeStreamer {
                do {
                    let live = try await activeStreamer.finish()
                    try Task.checkCancellation()
                    if activeStreamer is OpenAIRealtimeStreamer {
                        asrResult = await fullRecordingPass(
                            live: live, audioURL: persistedURL, durationMS: durationMS, config: config
                        )
                    } else {
                        asrResult = live
                    }
                } catch let streamError as CloudError where streamError.code != "no_speech" {
                    asrResult = try await transcribeSavedAudio(persistedURL, config: config, contextHint: contextHint)
                }
            } else {
                asrResult = try await transcribeSavedAudio(persistedURL, config: config, contextHint: contextHint)
            }
        } catch let cloudErr as CloudError {
            item.state = cloudErr.retryable ? .failedRetryable : .cancelled
            item.errorCode = cloudErr.code
            item.errorMessage = cloudErr.message
            item.updatedAt = Date()
            try? database.savePipelineHistory(item)
            throw cloudErr
        } catch is CancellationError {
            markCancelled(&item)
            throw CancellationError()
        }

        item.rawText = asrResult.text
        item.asrModel = asrResult.model
        item.asrMS = asrResult.durationMS
        item.state = .polishing
        item.updatedAt = Date()
        try database.savePipelineHistory(item)

        // Cancelled while transcribing: no polish call (a paid request) and no pasted result.
        try stopIfCancelled(&item)

        // Shield spoken triggers before formatting or vocabulary substitutions can change them.
        let rawShielded = TextPipeline.shieldSnippets(asrResult.text, snippets: snippets)
        let formatting = TextPipeline.formattedPass(rawShielded.text, vocab: vocab,
                                                    smart: profile.smartFormatting && profile.strength != .verbatim)
        let shielded = TextPipeline.ShieldedText(text: formatting.text, tokens: rawShielded.tokens)

        var finalText = TextPipeline.restoreSnippets(shielded.text, tokens: shielded.tokens)
        var polished = false
        var usedFallbackProvider = false

        let structurePrompt = profile.structurePrompts && shielded.text.lowercased().hasPrefix("structure prompt:")
        if profile.strength == .verbatim {
            finalText = asrResult.text
            item.polishSkippedReason = "verbatim"
        } else if asrResult.model == "apple-offline" {
            item.polishSkippedReason = "offline"
        } else if formatting.structured && !structurePrompt {
            // Layout is deterministic. Preserve it through delivery and avoid a second rewrite.
            item.polishSkippedReason = "structured_formatting"
        } else if !structurePrompt, let skipReason = TextPipeline.shouldSkipPolish(shielded.text, tone: tone),
                  profile.strength == .legacy || skipReason == "too_short" {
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
                    profile: profile,
                    structurePrompt: structurePrompt,
                    config: config
                )
                if polishOut.isTruncated {
                    item.polishModel = polishOut.model
                    item.polishMS = polishOut.durationMS
                    item.polishSkippedReason = "truncated"
                } else if !TextPipeline.protectedWritingLiteralsIntact(source: shielded.text, candidate: polishOut.text) {
                    item.polishModel = polishOut.model
                    item.polishMS = polishOut.durationMS
                    item.semanticGuardTriggered = true
                    item.polishSkippedReason = "writing_literal"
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
                        polishedCandidate: polishOut.text,
                        allowExpansion: structurePrompt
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
            } catch is CancellationError {
                markCancelled(&item)
                throw CancellationError()
            } catch {
                item.polishSkippedReason = "worker_error"
            }
        } else {
            item.polishSkippedReason = "disabled"
        }

        // A provider may finish as Cancel arrives. Commit only while the request is active.
        try stopIfCancelled(&item)
        if item.polishedText.isEmpty {
            item.polishedText = finalText
        }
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
            throw error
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

    /// Shared selection rewrite entry point. A rejected result always carries the original text.
    public func rewriteSelection(
        selection: String,
        instruction: String,
        transform: TransformSpec? = nil,
        source: AudioSourceKind = .macCommand,
        includeVocabularyHint: Bool = true
    ) async throws -> CommandPipelineResult {
        try await processCommand(typedInstruction: instruction, selectionText: selection,
                                 transform: transform, source: source, includeVocabularyHint: includeVocabularyHint)
    }

    public func processCommand(
        requestID: String = UUID().uuidString.lowercased(),
        audioURL: URL? = nil,
        typedInstruction: String? = nil,
        selectionText: String,
        transform: TransformSpec? = nil,
        context: FieldContext? = nil,
        source: AudioSourceKind = .macCommand,
        includeVocabularyHint: Bool = true,
        activeStreamer: (any RealtimeTranscriptionStreamer)? = nil
    ) async throws -> CommandPipelineResult {
        defer { activeStreamer?.cancel() }
        try Task.checkCancellation()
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
            if let transform {
                instruction = transform.instruction
            } else if let typed = typedInstruction?.trimmingCharacters(in: .whitespacesAndNewlines), !typed.isEmpty {
                instruction = typed
            } else if let audioURL {
                let asr: TranscriptionResult
                if let activeStreamer {
                    do {
                        asr = try await activeStreamer.finish()
                    } catch let streamError as CloudError where streamError.code != "no_speech" {
                        asr = try await transcriber.transcribeWithConfig(audioURL: audioURL, config: config)
                    }
                } else {
                    asr = try await transcriber.transcribeWithConfig(audioURL: audioURL, config: config)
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
            try database.savePipelineHistory(item)

            try Task.checkCancellation()
            polishOut = try await polisher.rewriteSelection(
                instruction: instruction,
                selection: selectionText,
                vocabularyHint: includeVocabularyHint
                    ? TextPipeline.relevantVocabularyHint(vocab, in: instruction + "\n" + selectionText)
                    : "",
                config: config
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

        let policy: GuardPolicy = (transform?.isExpanding == true) ? .expanding : .rewrite
        var verdict = TextPipeline.evaluateRewrite(
            selection: selectionText,
            instruction: instruction,
            output: polishOut.text,
            truncated: polishOut.isTruncated,
            guard: policy
        )
        if let transform, WritingTransformPreset.allCases.contains(where: { $0.spec.id == transform.id }),
           (!TextPipeline.protectedWritingLiteralsIntact(source: selectionText, candidate: polishOut.text)
            || !TextPipeline.protectedValuesIntact(source: selectionText, candidate: polishOut.text)) {
            verdict = GuardVerdict(ok: false, reason: "writing_literal")
        }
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

        if verdict.ok { triggerBackgroundSync() }
        return CommandPipelineResult(item: item, rewrittenText: verdict.ok ? polishOut.text : selectionText,
                                     verdict: verdict, unchanged: verdict.ok ? unchanged : true)
    }

    public func retryFailedItem(id: String) async throws -> DictationPipelineResult {
        guard activeRetries.withLock({ $0.insert(id).inserted }) else {
            throw CloudError(code: "busy_timeout", message: "This dictation is already being retried.", retryable: false)
        }
        defer { activeRetries.withLock { _ = $0.remove(id) } }
        guard let item = database.historyItem(id: id),
              item.state == .failedRetryable, item.deletedAt == nil,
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

    private static func transcriptionContext(_ context: FieldContext?) -> String {
        [context?.appName, context?.windowTitle, context?.surroundingText]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " | ")
    }

    /// Transcribe a meeting chunk without creating dictation history or applying polish.
    public func transcribeMeetingChunk(audioURL: URL) async throws -> String {
        try await meetingTranscriptionResult {
            try await self.transcribeSavedAudio(audioURL, config: self.vault.loadConfig(), contextHint: "").text
        }
    }

    private func transcribeSavedAudio(
        _ audioURL: URL,
        config: CloudConfig,
        contextHint: String
    ) async throws -> TranscriptionResult {
        try Task.checkCancellation()
        #if os(iOS)
        // Retry the complete file after a live connection drops. If the speech
        // model is available, prefer it to a second upload over a poor link.
        if config.offlineReady == true {
            do {
                return try await FamilyOffline.transcribe(audioURL)
            } catch {
                try Task.checkCancellation()
                if config.family == nil {
                    throw CloudError(code: "offline", message: "Local speech was unavailable. Check the offline model in Personal Flow.", retryable: true)
                }
            }
        }
        #endif
        let uploadURL = await compressIfLarge(url: audioURL)
        defer { if uploadURL != audioURL { try? FileManager.default.removeItem(at: uploadURL) } }
        for attempt in 0...1 {
            do {
                return try await transcriber.transcribeWithConfig(audioURL: uploadURL, config: config, contextHint: contextHint)
            } catch let error as CloudError where attempt == 0 && config.family?.isCloud == true && error.code == "network_unreachable" {
                try await Task.sleep(for: .milliseconds(550))
            }
        }
        throw CloudError(code: "network_unreachable", message: "Reconnect and retry from History.", retryable: true)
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
