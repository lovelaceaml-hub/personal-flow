import Foundation

/// Streams 16 kHz mono PCM16 audio over Deepgram's Nova-3 WebSocket (`/v1/listen`)
/// for sub-300 ms live captions and post-release transcription.
actor DeepgramRealtimeStreamer: RealtimeTranscriptionStreamer {
    private let apiKey: String
    private let model: String
    private let vocabularyHint: String
    private let factory: any RealtimeWebSocketFactory
    private let onPartialTranscript: (@Sendable (String) -> Void)?

    private var connection: (any RealtimeWebSocketConnection)?
    private var receiveTask: Task<Void, Never>?
    private var ingestTask: Task<Void, Never>?
    private let chunkContinuation: AsyncStream<Data>.Continuation
    private let chunkStream: AsyncStream<Data>
    /// Records whether each enqueued chunk was accepted into the buffer (tests read it).
    nonisolated let intake = ChunkIntakeProbe()

    private var isClosed = false
    private var finishRequested = false
    /// Set only when Deepgram confirms the end of the stream (Metadata after CloseStream).
    private var serverFinished = false
    private var ingestDone = false
    private var finalizedSegments: [String] = []
    private var finalConfidences: [Double] = []
    private var currentInterim: String = ""
    private var lastPreview = ""
    private var terminalError: CloudError?

    init(
        apiKey: String,
        model: String = "nova-3",
        vocabularyHint: String = "",
        factory: any RealtimeWebSocketFactory = URLSessionRealtimeWebSocketFactory(),
        onPartialTranscript: (@Sendable (String) -> Void)? = nil
    ) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = model
        self.vocabularyHint = vocabularyHint
        self.factory = factory
        self.onPartialTranscript = onPartialTranscript
        // Unbounded on purpose: ~3.2 KB per 100 ms chunk, so a 10-minute dictation buffers about 19 MB.
        // A bounded buffer discards the oldest audio without any error, which splices gaps into the text.
        let (stream, cont) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .unbounded)
        self.chunkStream = stream
        self.chunkContinuation = cont
    }

    /// Thread-safe, ordered entry point for audio-tap callbacks.
    nonisolated func enqueuePCM16_16kHz(_ data: Data) {
        guard !data.isEmpty else { return }
        switch chunkContinuation.yield(data) {
        case .enqueued:
            intake.record(accepted: true)
        case .dropped, .terminated:
            // Once the ingest or receive side has failed, the buffer is closed: nothing accumulates.
            intake.record(accepted: false)
        @unknown default:
            intake.record(accepted: false)
        }
    }

    func start() async {
        guard !isClosed, !finishRequested, connection == nil else { return }
        guard !apiKey.isEmpty else {
            terminalError = CloudError(code: "unauthorized", message: "Deepgram API key is empty.", retryable: false)
            return
        }

        var components = URLComponents(string: "wss://api.deepgram.com/v1/listen")!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "model", value: model),
            URLQueryItem(name: "encoding", value: "linear16"),
            URLQueryItem(name: "sample_rate", value: "16000"),
            URLQueryItem(name: "channels", value: "1"),
            URLQueryItem(name: "interim_results", value: "true"),
            URLQueryItem(name: "smart_format", value: "true"),
            URLQueryItem(name: "punctuate", value: "true"),
            URLQueryItem(name: "endpointing", value: "300"),
            // Deepgram keeps audio and transcripts for model training unless this is sent.
            // With it, Deepgram retains nothing (no price change on PAYG/Growth since 2026-03-05).
            URLQueryItem(name: "mip_opt_out", value: "true")
        ]
        for term in Self.keyterms(from: vocabularyHint) {
            items.append(URLQueryItem(name: "keyterm", value: term))
        }
        components.queryItems = items

        guard let url = components.url else {
            terminalError = CloudError(code: "bad_request", message: "Invalid Deepgram WebSocket URL.", retryable: false)
            return
        }

        var req = URLRequest(url: url)
        req.setValue("Token \(apiKey)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 15

        let conn = factory.connect(request: req)
        self.connection = conn

        receiveTask = Task { [weak self] in
            await self?.receiveLoop(conn: conn)
        }
        ingestTask = Task { [weak self] in
            await self?.ingestLoop(conn: conn)
        }
    }

    /// Ends the live stream and returns the final text. Fails closed: unless Deepgram confirms
    /// the end of the stream, this throws `stream_incomplete`, and the caller transcribes the saved
    /// WAV instead. One deadline covers draining audio, the end-of-stream handshake and the final
    /// Metadata, so the timeout is a real bound on the whole call.
    func finish(timeoutSeconds: TimeInterval = 4.0) async throws -> TranscriptionResult {
        let started = Date()
        let deadline = started.addingTimeInterval(timeoutSeconds)
        finishRequested = true
        chunkContinuation.finish()

        guard let conn = connection else {
            closeInternal()
            throw CloudError(code: "stream_unavailable", message: "Deepgram streaming session did not start.", retryable: true)
        }

        while !ingestDone && terminalError == nil && !isClosed && !Task.isCancelled && Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        // A cancelled dictation (or cancel() from the keyboard) stops here instead of waiting out the deadline.
        if isClosed || Task.isCancelled {
            closeInternal()
            throw CancellationError()
        }
        if let err = terminalError {
            closeInternal()
            throw err
        }
        guard ingestDone else {
            closeInternal()
            throw Self.incomplete("Deepgram audio did not finish sending in time.")
        }

        do {
            // Bounded: a stalled socket send cannot hold finish() past the deadline (plus a 0.25 s floor).
            try await BoundedSend.run(
                timeout: max(0.25, deadline.timeIntervalSinceNow),
                timeoutMessage: "Deepgram end-of-stream send did not complete in time."
            ) {
                try await conn.sendText(#"{"type":"Finalize"}"#)
                try await conn.sendText(#"{"type":"CloseStream"}"#)
            }
        } catch {
            closeInternal()
            try Task.checkCancellation()
            throw Self.incomplete("Deepgram end-of-stream send failed: \(error.localizedDescription)")
        }

        while !serverFinished && terminalError == nil && !isClosed && !Task.isCancelled && Date() < deadline {
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        if isClosed || Task.isCancelled {
            closeInternal()
            throw CancellationError()
        }
        if let err = terminalError {
            closeInternal()
            throw err
        }
        let completed = serverFinished
        let text = assembledFinalText()
        let confidence = finalConfidences.isEmpty ? nil : finalConfidences.reduce(0, +) / Double(finalConfidences.count)
        closeInternal()

        guard completed else {
            throw Self.incomplete("Deepgram did not confirm the final transcript in time.")
        }
        if text.isEmpty {
            throw CloudError(code: "no_speech", message: "No speech detected in Deepgram stream.", retryable: false)
        }

        let elapsed = max(1, Int(Date().timeIntervalSince(started) * 1000))
        return TranscriptionResult(text: text, model: "deepgram-\(model)+realtime", durationMS: elapsed, confidence: confidence)
    }

    private static func incomplete(_ message: String) -> CloudError {
        CloudError(code: "stream_incomplete", message: message, retryable: true)
    }

    nonisolated func cancel() {
        Task { await self.closeInternal() }
    }

    // MARK: - Internal Loops

    private func ingestLoop(conn: any RealtimeWebSocketConnection) async {
        defer { ingestDone = true }
        for await chunk in chunkStream {
            if isClosed { break }
            do {
                try await conn.sendData(chunk)
            } catch {
                // A send failure is never silent, before or during finish: the stream is incomplete.
                if !isClosed && terminalError == nil {
                    terminalError = finishRequested
                        ? Self.incomplete("Deepgram audio send failed during finish: \(error.localizedDescription)")
                        : CloudError(code: "network_unreachable", message: "Deepgram audio send failed: \(error.localizedDescription)", retryable: true)
                }
                // Stop buffering now. Later enqueues are rejected instead of growing memory with no consumer.
                chunkContinuation.finish()
                break
            }
        }
    }

    private func receiveLoop(conn: any RealtimeWebSocketConnection) async {
        while !isClosed {
            do {
                let raw = try await conn.receiveText()
                guard !isClosed else { break }
                handleServerMessage(raw)
                if terminalError != nil {
                    chunkContinuation.finish()
                    ingestTask?.cancel()
                    break
                }
            } catch {
                // A socket that drops before Metadata is an incomplete stream, not a finished one.
                if !isClosed && !serverFinished && terminalError == nil {
                    terminalError = finishRequested
                        ? Self.incomplete("Deepgram WebSocket closed before the final transcript: \(error.localizedDescription)")
                        : CloudError(code: "network_unreachable", message: "Deepgram WebSocket disconnected: \(error.localizedDescription)", retryable: true)
                }
                // A dead socket means no audio will be consumed, so stop buffering as well.
                chunkContinuation.finish()
                break
            }
        }
    }

    private func handleServerMessage(_ raw: String) {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }

        let type = obj["type"] as? String ?? ""
        if type == "Error" || obj["err_code"] != nil {
            let msg = (obj["message"] as? String) ?? (obj["description"] as? String) ?? "Deepgram streaming error."
            let code = ((obj["err_code"] as? String)?.lowercased().contains("auth") == true) ? "unauthorized" : "provider_unavailable"
            terminalError = CloudError(code: code, message: msg, retryable: code != "unauthorized")
            return
        }

        if type == "Metadata" {
            if finishRequested {
                serverFinished = true
            }
            return
        }

        guard type == "Results" else { return }

        let channel = obj["channel"] as? [String: Any]
        let alternatives = channel?["alternatives"] as? [[String: Any]]
        guard let rawTranscript = alternatives?.first?["transcript"] as? String else { return }
        let transcript = rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let isFinal = obj["is_final"] as? Bool ?? false

        if isFinal {
            if !transcript.isEmpty {
                finalizedSegments.append(transcript)
                if let confidence = alternatives?.first?["confidence"] as? Double {
                    finalConfidences.append(confidence)
                }
            }
            currentInterim = ""
        } else {
            currentInterim = transcript
        }

        guard let onPartialTranscript else { return }
        let live = assembledLiveText()
        guard live != lastPreview else { return }
        lastPreview = live
        onPartialTranscript(live)
    }

    private func assembledLiveText() -> String {
        var parts = finalizedSegments
        if !currentInterim.isEmpty {
            parts.append(currentInterim)
        }
        return parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func assembledFinalText() -> String {
        if !finalizedSegments.isEmpty {
            return finalizedSegments.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return currentInterim.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func closeInternal() {
        isClosed = true
        chunkContinuation.finish()
        receiveTask?.cancel()
        receiveTask = nil
        ingestTask?.cancel()
        ingestTask = nil
        connection?.close()
        connection = nil
    }

    static func keyterms(from hint: String) -> [String] {
        guard !hint.isEmpty else { return [] }
        var out: [String] = []
        var seen: Set<String> = []
        for raw in hint.split(separator: ",") {
            let term = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty, term.count <= 32, !seen.contains(term) else { continue }
            seen.insert(term)
            out.append(term)
            if out.count >= 30 { break }
        }
        return out
    }
}
