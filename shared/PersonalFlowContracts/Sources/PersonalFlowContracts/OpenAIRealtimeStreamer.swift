import Foundation

public protocol RealtimeWebSocketConnection: Sendable {
    func sendText(_ text: String) async throws
    func receiveText() async throws -> String
    func close()
}

public protocol RealtimeWebSocketFactory: Sendable {
    func connect(request: URLRequest) -> any RealtimeWebSocketConnection
}

public final class URLSessionRealtimeWebSocketConnection: RealtimeWebSocketConnection, @unchecked Sendable {
    private let task: URLSessionWebSocketTask

    public init(task: URLSessionWebSocketTask) {
        self.task = task
        self.task.resume()
    }

    public func sendText(_ text: String) async throws {
        try await task.send(.string(text))
    }

    public func receiveText() async throws -> String {
        let msg = try await task.receive()
        switch msg {
        case .string(let s):
            return s
        case .data(let d):
            return String(data: d, encoding: .utf8) ?? ""
        @unknown default:
            return ""
        }
    }

    public func close() {
        task.cancel(with: .normalClosure, reason: nil)
    }
}

public struct URLSessionRealtimeWebSocketFactory: RealtimeWebSocketFactory {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func connect(request: URLRequest) -> any RealtimeWebSocketConnection {
        URLSessionRealtimeWebSocketConnection(task: session.webSocketTask(with: request))
    }
}

public enum PCMResampler {
    /// Deterministic 3:2 linear upsample from 16 kHz mono Int16 LE to 24 kHz mono Int16 LE.
    public static func upsample16kTo24k(_ pcm16LE: Data) -> Data {
        let sampleCount = pcm16LE.count / 2
        guard sampleCount > 0 else { return Data() }

        var output = Data(capacity: (sampleCount / 2) * 6 + 6)
        pcm16LE.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: Int16.self) else { return }
            var i = 0
            while i + 1 < sampleCount {
                let s0 = Int32(Int16(littleEndian: base[i]))
                let s1 = Int32(Int16(littleEndian: base[i + 1]))
                let out0 = Int16(clamping: s0).littleEndian
                let out1 = Int16(clamping: (s0 * 2 + s1) / 3).littleEndian
                let out2 = Int16(clamping: (s0 + s1 * 2) / 3).littleEndian
                withUnsafeBytes(of: out0) { output.append(contentsOf: $0) }
                withUnsafeBytes(of: out1) { output.append(contentsOf: $0) }
                withUnsafeBytes(of: out2) { output.append(contentsOf: $0) }
                i += 2
            }
            if i < sampleCount {
                let last = Int16(littleEndian: base[i]).littleEndian
                withUnsafeBytes(of: last) { output.append(contentsOf: $0) }
                withUnsafeBytes(of: last) { output.append(contentsOf: $0) }
            }
        }
        return output
    }
}

/// Streams 16 kHz mono PCM16 audio over OpenAI's GA Realtime transcription WebSocket
/// while the user holds the dictation key, so release-to-transcript latency is sub-second.
public actor OpenAIRealtimeStreamer {
    private let apiKey: String
    private let model: String
    private let vocabularyHint: String
    private let contextHint: String
    private let factory: any RealtimeWebSocketFactory
    private let onPartialTranscript: (@Sendable (String) -> Void)?

    private var connection: (any RealtimeWebSocketConnection)?
    private var receiveTask: Task<Void, Never>?
    private var isReady = false
    private var isClosed = false
    private var pending24kBytes = Data()
    private var totalAppendedBytes = 0
    private var bytesSinceLastCommit = 0
    private var speechActiveSinceCommit = false
    private var waitingForManualCommitAck = false

    private var orderedItemIDs: [String] = []
    private var partials: [String: String] = [:]
    private var completed: [String: String] = [:]
    private var terminalError: CloudError?

    private static let minChunkBytes24k = 4800  // 100 ms at 24 kHz mono Int16
    private static let maxSliceBytes24k = 9600  // 200 ms at 24 kHz mono Int16

    public init(
        apiKey: String,
        model: String = "gpt-4o-transcribe",
        vocabularyHint: String = "",
        contextHint: String = "",
        factory: any RealtimeWebSocketFactory = URLSessionRealtimeWebSocketFactory(),
        onPartialTranscript: (@Sendable (String) -> Void)? = nil
    ) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = model
        self.vocabularyHint = vocabularyHint
        self.contextHint = contextHint
        self.factory = factory
        self.onPartialTranscript = onPartialTranscript
    }

    public func start() async {
        guard !isClosed, connection == nil else { return }
        guard !apiKey.isEmpty else {
            terminalError = CloudError(code: "unauthorized", message: "OpenAI API key is empty.", retryable: false)
            return
        }

        var req = URLRequest(url: URL(string: "wss://api.openai.com/v1/realtime?intent=transcription")!)
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 15

        let conn = factory.connect(request: req)
        self.connection = conn

        do {
            let initial = try await conn.receiveText()
            if let err = parseErrorEvent(initial) {
                terminalError = err
                closeInternal()
                return
            }

            let prompt = buildPrompt()
            var transcriptionObj: [String: Any] = [
                "model": model,
                "language": "en",
            ]
            if !prompt.isEmpty {
                transcriptionObj["prompt"] = prompt
            }

            let update: [String: Any] = [
                "type": "session.update",
                "session": [
                    "type": "transcription",
                    "audio": [
                        "input": [
                            "format": ["type": "audio/pcm", "rate": 24000],
                            "transcription": transcriptionObj,
                            "noise_reduction": ["type": "near_field"],
                            "turn_detection": [
                                "type": "server_vad",
                                "threshold": 0.5,
                                "prefix_padding_ms": 250,
                                "silence_duration_ms": 250,
                            ],
                        ],
                    ],
                ],
            ]
            let data = try JSONSerialization.data(withJSONObject: update)
            guard let jsonStr = String(data: data, encoding: .utf8) else { return }
            try await conn.sendText(jsonStr)

            let updated = try await conn.receiveText()
            if let err = parseErrorEvent(updated) {
                terminalError = err
                closeInternal()
                return
            }

            isReady = true
            startReceiveLoop(conn: conn)
            await flushPendingChunks(force: false)
        } catch {
            if !isClosed {
                terminalError = CloudError(
                    code: "stream_failed",
                    message: "Realtime connection failed: \(error.localizedDescription)",
                    retryable: true
                )
                closeInternal()
            }
        }
    }

    public func appendPCM16_16kHz(_ data: Data) async {
        guard !isClosed, !data.isEmpty else { return }
        let upsampled = PCMResampler.upsample16kTo24k(data)
        guard !upsampled.isEmpty else { return }
        pending24kBytes.append(upsampled)
        if isReady && pending24kBytes.count >= Self.minChunkBytes24k {
            await flushPendingChunks(force: false)
        }
    }

    public func finish(timeoutSeconds: Double = 2.8) async throws -> TranscriptionResult {
        let releaseStart = Date()

        // Allow brief handshake completion if user did a very short tap (< 500ms).
        let handshakeDeadline = Date().addingTimeInterval(0.8)
        while !isReady && terminalError == nil && !isClosed && Date() < handshakeDeadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }

        if let err = terminalError {
            closeInternal()
            throw err
        }
        guard isReady, let conn = connection else {
            closeInternal()
            throw CloudError(code: "stream_failed", message: "Realtime stream was not ready.", retryable: true)
        }

        await flushPendingChunks(force: true)

        let shouldCommit = (speechActiveSinceCommit && bytesSinceLastCommit >= Self.minChunkBytes24k)
            || (orderedItemIDs.isEmpty && totalAppendedBytes >= Self.minChunkBytes24k)
        if shouldCommit {
            waitingForManualCommitAck = true
            try? await conn.sendText("{\"type\":\"input_audio_buffer.commit\"}")
            let commitDeadline = Date().addingTimeInterval(0.35)
            while waitingForManualCommitAck && terminalError == nil && Date() < commitDeadline {
                try? await Task.sleep(nanoseconds: 15_000_000)
            }
        }

        let waitDeadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < waitDeadline {
            if let err = terminalError {
                closeInternal()
                throw err
            }
            if !orderedItemIDs.isEmpty && orderedItemIDs.allSatisfy({ completed[$0] != nil }) {
                break
            }
            if orderedItemIDs.isEmpty && !waitingForManualCommitAck && !speechActiveSinceCommit {
                break
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }

        closeInternal()

        if let err = terminalError {
            throw err
        }
        guard orderedItemIDs.allSatisfy({ completed[$0] != nil }) else {
            throw CloudError(
                code: "stream_incomplete",
                message: "Realtime stream timed out; falling back to saved recording.",
                retryable: true
            )
        }

        let joined = orderedItemIDs
            .compactMap { completed[$0]?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !joined.isEmpty else {
            throw CloudError(code: "no_speech", message: "No speech detected in recording.", retryable: false)
        }

        let elapsed = max(1, Int(Date().timeIntervalSince(releaseStart) * 1000))
        return TranscriptionResult(text: joined, model: "\(model)+realtime", durationMS: elapsed)
    }

    public nonisolated func cancel() {
        Task { await self.closeInternal() }
    }

    // MARK: - Internals

    private func flushPendingChunks(force: Bool) async {
        guard isReady, !isClosed, let conn = connection else { return }
        while !pending24kBytes.isEmpty {
            if !force && pending24kBytes.count < Self.minChunkBytes24k {
                break
            }
            let sliceCount = min(Self.maxSliceBytes24k, pending24kBytes.count)
            let chunk = pending24kBytes.prefix(sliceCount)
            pending24kBytes.removeFirst(sliceCount)
            totalAppendedBytes += sliceCount
            bytesSinceLastCommit += sliceCount
            let payload = "{\"type\":\"input_audio_buffer.append\",\"audio\":\"\(chunk.base64EncodedString())\"}"
            do {
                try await conn.sendText(payload)
            } catch {
                terminalError = CloudError(
                    code: "stream_failed",
                    message: "Realtime send failed: \(error.localizedDescription)",
                    retryable: true
                )
                break
            }
        }
    }

    private func startReceiveLoop(conn: any RealtimeWebSocketConnection) {
        receiveTask?.cancel()
        receiveTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let msg = try await conn.receiveText()
                    guard let self else { return }
                    await self.handleServerMessage(msg)
                } catch {
                    break
                }
            }
        }
    }

    private func handleServerMessage(_ text: String) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else {
            return
        }

        switch type {
        case "input_audio_buffer.speech_started":
            speechActiveSinceCommit = true

        case "input_audio_buffer.committed":
            speechActiveSinceCommit = false
            bytesSinceLastCommit = 0
            waitingForManualCommitAck = false
            if let itemID = json["item_id"] as? String, !orderedItemIDs.contains(itemID) {
                orderedItemIDs.append(itemID)
            }

        case "conversation.item.input_audio_transcription.delta":
            if let itemID = json["item_id"] as? String,
               let delta = json["delta"] as? String {
                if !orderedItemIDs.contains(itemID) {
                    orderedItemIDs.append(itemID)
                }
                partials[itemID, default: ""] += delta
                emitPartialPreview()
            }

        case "conversation.item.input_audio_transcription.completed":
            if let itemID = json["item_id"] as? String {
                if !orderedItemIDs.contains(itemID) {
                    orderedItemIDs.append(itemID)
                }
                let tr = (json["transcript"] as? String) ?? ""
                completed[itemID] = tr
                partials.removeValue(forKey: itemID)
                emitPartialPreview()
            }

        case "error":
            let errObj = json["error"] as? [String: Any]
            let code = errObj?["code"] as? String ?? "stream_error"
            if code == "input_audio_buffer_commit_empty" {
                waitingForManualCommitAck = false
                return
            }
            let message = errObj?["message"] as? String ?? "Realtime transcription error."
            terminalError = CloudError(code: code, message: message, retryable: true)

        default:
            break
        }
    }

    private func emitPartialPreview() {
        guard let onPartialTranscript else { return }
        let preview = orderedItemIDs
            .compactMap { id -> String? in
                let val = (completed[id] ?? partials[id])?.trimmingCharacters(in: .whitespacesAndNewlines)
                return (val?.isEmpty == false) ? val : nil
            }
            .joined(separator: " ")
        if !preview.isEmpty {
            onPartialTranscript(preview)
        }
    }

    private func parseErrorEvent(_ text: String) -> CloudError? {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["type"] as? String) == "error" else {
            return nil
        }
        let errObj = json["error"] as? [String: Any]
        let code = errObj?["code"] as? String ?? "stream_error"
        let msg = errObj?["message"] as? String ?? "Realtime session error."
        return CloudError(code: code, message: msg, retryable: true)
    }

    private func buildPrompt() -> String {
        var parts: [String] = []
        if !vocabularyHint.isEmpty {
            parts.append("Terms & spellings: \(vocabularyHint)")
        }
        if !contextHint.isEmpty {
            parts.append("Context: \(String(contextHint.prefix(350)))")
        }
        return String(parts.joined(separator: "\n").prefix(800))
    }

    private func closeInternal() {
        isClosed = true
        isReady = false
        receiveTask?.cancel()
        receiveTask = nil
        connection?.close()
        connection = nil
    }
}
