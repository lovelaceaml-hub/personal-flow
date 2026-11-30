import Foundation

/// Streams 16 kHz mono PCM16 audio over Deepgram's Nova-3 WebSocket (`/v1/listen`)
/// for sub-300 ms live captions and post-release transcription.
public actor DeepgramRealtimeStreamer: RealtimeTranscriptionStreamer {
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

    private var isClosed = false
    private var finishRequested = false
    private var serverFinished = false
    private var finalizedSegments: [String] = []
    private var currentInterim: String = ""
    private var terminalError: CloudError?

    public init(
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
        let (stream, cont) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .bufferingNewest(512))
        self.chunkStream = stream
        self.chunkContinuation = cont
    }

    /// Thread-safe, ordered entry point for audio-tap callbacks.
    public nonisolated func enqueuePCM16_16kHz(_ data: Data) {
        guard !data.isEmpty else { return }
        chunkContinuation.yield(data)
    }

    public func start() async {
        guard !isClosed, connection == nil else { return }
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
            URLQueryItem(name: "endpointing", value: "300")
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

    public func finish(timeoutSeconds: TimeInterval = 4.0) async throws -> TranscriptionResult {
        let started = Date()
        finishRequested = true
        chunkContinuation.finish()

        if let ingestTask {
            await ingestTask.value
        }

        if let err = terminalError {
            closeInternal()
            throw err
        }

        guard let conn = connection else {
            throw CloudError(code: "stream_unavailable", message: "Deepgram streaming session did not start.", retryable: true)
        }

        try? await conn.sendText(#"{"type":"Finalize"}"#)
        try? await conn.sendText(#"{"type":"CloseStream"}"#)

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if let err = terminalError {
                closeInternal()
                throw err
            }
            if serverFinished {
                break
            }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }

        let timedOut = !serverFinished && Date() >= deadline
        let text = assembledFinalText()
        closeInternal()

        if timedOut && text.isEmpty {
            throw CloudError(code: "stream_incomplete", message: "Deepgram streaming timed out before final transcript arrived.", retryable: true)
        }
        if text.isEmpty {
            throw CloudError(code: "no_speech", message: "No speech detected in Deepgram stream.", retryable: false)
        }

        let elapsed = max(1, Int(Date().timeIntervalSince(started) * 1000))
        return TranscriptionResult(text: text, model: "deepgram-\(model)+realtime", durationMS: elapsed)
    }

    public nonisolated func cancel() {
        Task { await self.closeInternal() }
    }

    // MARK: - Internal Loops

    private func ingestLoop(conn: any RealtimeWebSocketConnection) async {
        for await chunk in chunkStream {
            if isClosed { break }
            do {
                try await conn.sendData(chunk)
            } catch {
                if !isClosed && !finishRequested {
                    terminalError = CloudError(code: "network_unreachable", message: "Deepgram audio send failed: \(error.localizedDescription)", retryable: true)
                }
                break
            }
        }
    }

    private func receiveLoop(conn: any RealtimeWebSocketConnection) async {
        while !isClosed {
            do {
                let raw = try await conn.receiveText()
                handleServerMessage(raw)
            } catch {
                if !isClosed {
                    if finishRequested {
                        serverFinished = true
                    } else if terminalError == nil {
                        terminalError = CloudError(code: "network_unreachable", message: "Deepgram WebSocket disconnected: \(error.localizedDescription)", retryable: true)
                    }
                }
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
        let transcript = (alternatives?.first?["transcript"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let isFinal = obj["is_final"] as? Bool ?? false
        let fromFinalize = obj["from_finalize"] as? Bool ?? false

        if isFinal {
            if !transcript.isEmpty {
                finalizedSegments.append(transcript)
            }
            currentInterim = ""
        } else {
            currentInterim = transcript
        }

        let live = assembledLiveText()
        if !live.isEmpty {
            onPartialTranscript?(live)
        }

        if finishRequested && fromFinalize {
            serverFinished = true
        }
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
            if out.count >= 15 { break }
        }
        return out
    }
}
