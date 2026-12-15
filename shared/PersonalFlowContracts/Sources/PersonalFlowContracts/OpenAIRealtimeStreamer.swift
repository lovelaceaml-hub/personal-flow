import Foundation

protocol RealtimeWebSocketConnection: Sendable {
    func sendText(_ text: String) async throws
    func sendData(_ data: Data) async throws
    func receiveText() async throws -> String
    func close()
}

extension RealtimeWebSocketConnection {
    func sendData(_ data: Data) async throws {
        throw CloudError(code: "unsupported", message: "Binary WebSocket frames unsupported.", retryable: false)
    }
}

public protocol RealtimeTranscriptionStreamer: AnyObject, Sendable {
    func start() async
    nonisolated func enqueuePCM16_16kHz(_ data: Data)
    func finish(timeoutSeconds: TimeInterval) async throws -> TranscriptionResult
    func cancel()
}

public extension RealtimeTranscriptionStreamer {
    func finish() async throws -> TranscriptionResult {
        try await finish(timeoutSeconds: 4.0)
    }
}

protocol RealtimeWebSocketFactory: Sendable {
    func connect(request: URLRequest) -> any RealtimeWebSocketConnection
}

final class URLSessionRealtimeWebSocketConnection: RealtimeWebSocketConnection, @unchecked Sendable {
    private let task: URLSessionWebSocketTask

    init(task: URLSessionWebSocketTask) {
        self.task = task
        self.task.resume()
    }

    func sendText(_ text: String) async throws {
        try await task.send(.string(text))
    }

    func sendData(_ data: Data) async throws {
        try await task.send(.data(data))
    }

    func receiveText() async throws -> String {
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

    func close() {
        task.cancel(with: .normalClosure, reason: nil)
    }
}

struct URLSessionRealtimeWebSocketFactory: RealtimeWebSocketFactory {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func connect(request: URLRequest) -> any RealtimeWebSocketConnection {
        URLSessionRealtimeWebSocketConnection(task: session.webSocketTask(with: request))
    }
}

enum PCMResampler {
    /// Deterministic 3:2 linear upsample from 16 kHz mono Int16 LE to 24 kHz mono Int16 LE.
    static func upsample16kTo24k(_ pcm16LE: Data) -> Data {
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
actor OpenAIRealtimeStreamer: RealtimeTranscriptionStreamer {
    private let apiKey: String
    private let model: String
    private let contextHint: String
    private let factory: any RealtimeWebSocketFactory
    private let onPartialTranscript: (@Sendable (String) -> Void)?

    private var connection: (any RealtimeWebSocketConnection)?
    private var receiveTask: Task<Void, Never>?
    private var ingestTask: Task<Void, Never>?
    private let chunkContinuation: AsyncStream<Data>.Continuation
    private let chunkStream: AsyncStream<Data>
    private var isReady = false
    private var isClosed = false
    private var ingestDone = false
    /// Records whether each enqueued chunk was accepted into the buffer (tests read it).
    nonisolated let intake = ChunkIntakeProbe()
    private var pending24kBytes = Data()
    private var totalAppendedBytes = 0
    private var bytesSinceLastCommit = 0
    private var speechActiveSinceCommit = false
    /// 24 kHz bytes since the last commit whose energy is above the speech floor. Server VAD can miss
    /// the onset of a phrase, so audio that was never acknowledged still needs a manual commit.
    private var voicedBytesSinceCommit = 0
    /// Audio sent after the server's last speech_stopped. A late `committed` ack for the earlier
    /// phrase must not zero these, or the next phrase's audio is never committed at finish().
    private var bytesSinceSpeechStopped = 0
    private var voicedBytesSinceSpeechStopped = 0
    private var waitingForManualCommitAck = false

    private var orderedItemIDs: [String] = []
    private var partials: [String: String] = [:]
    private var completed: [String: String] = [:]
    private var terminalError: CloudError?

    private static let minChunkBytes24k = 4800        // 100 ms at 24 kHz mono Int16
    private static let maxSliceBytes24k = 9600        // 200 ms at 24 kHz mono Int16
    private static let maxPending24kBytes = 2_097_152 // 2 MB cap if handshake stalls
    private static let sendTimeoutSeconds = 1.5       // per-send bound, so a stalled socket cannot hang the stream
    /// Mean-square energy of a 16 kHz frame above this is treated as speech (about -40 dBFS RMS).
    static let voicedRMSFloor = 0.01 * 32768.0

    init(
        apiKey: String,
        model: String = "gpt-4o-transcribe",
        contextHint: String = "",
        factory: any RealtimeWebSocketFactory = URLSessionRealtimeWebSocketFactory(),
        onPartialTranscript: (@Sendable (String) -> Void)? = nil
    ) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = model
        self.contextHint = contextHint
        self.factory = factory
        self.onPartialTranscript = onPartialTranscript
        // Unbounded: a bounded buffer discards the oldest audio silently. The explicit
        // `stream_overflow` check on the pending 24 kHz bytes below remains the backstop.
        let (stream, cont) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .unbounded)
        self.chunkStream = stream
        self.chunkContinuation = cont
    }

    /// Thread-safe, ordered entry point for audio-tap callbacks (avoids spawning racing Tasks per buffer).
    nonisolated func enqueuePCM16_16kHz(_ data: Data) {
        guard !data.isEmpty else { return }
        switch chunkContinuation.yield(data) {
        case .enqueued:
            intake.record(accepted: true)
        case .dropped, .terminated:
            intake.record(accepted: false)
        @unknown default:
            intake.record(accepted: false)
        }
    }

    func start() async {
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
            guard !isClosed else { return }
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
                                // Quieter speech counts, and pieces are cut less often: 250 ms
                                // pauses split sentences mid-thought and dropped boundary words.
                                "threshold": 0.35,
                                "prefix_padding_ms": 450,
                                "silence_duration_ms": 600,
                            ],
                        ],
                    ],
                ],
            ]
            let data = try JSONSerialization.data(withJSONObject: update)
            guard let jsonStr = String(data: data, encoding: .utf8) else { return }
            try await conn.sendText(jsonStr)

            let updated = try await conn.receiveText()
            guard !isClosed else { return }
            if let err = parseErrorEvent(updated) {
                terminalError = err
                closeInternal()
                return
            }

            isReady = true
            startReceiveLoop(conn: conn)
            startIngestLoop()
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

    func appendPCM16_16kHz(_ data: Data) async {
        guard !isClosed, terminalError == nil, !data.isEmpty else { return }
        let upsampled = PCMResampler.upsample16kTo24k(data)
        guard !upsampled.isEmpty else { return }
        if pending24kBytes.count + upsampled.count > Self.maxPending24kBytes {
            terminalError = CloudError(
                code: "stream_overflow",
                message: "Realtime handshake stalled; falling back to saved recording.",
                retryable: true
            )
            closeInternal()
            return
        }
        if Self.isVoiced(data) {
            voicedBytesSinceCommit += upsampled.count
            voicedBytesSinceSpeechStopped += upsampled.count
        }
        pending24kBytes.append(upsampled)
        if isReady && pending24kBytes.count >= Self.minChunkBytes24k {
            await flushPendingChunks(force: false)
        }
    }

    func finish(timeoutSeconds: Double = 2.8) async throws -> TranscriptionResult {
        let releaseStart = Date()
        chunkContinuation.finish()

        // Allow brief handshake completion if user did a very short tap (< 500ms).
        let deadline = releaseStart.addingTimeInterval(timeoutSeconds)
        let handshakeDeadline = min(deadline, releaseStart.addingTimeInterval(0.8))
        while !isReady && terminalError == nil && !isClosed && !Task.isCancelled && Date() < handshakeDeadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }

        // Bounded: the ingest loop drains buffered audio, but a stalled send must not hold finish() past
        // the budget. If it has not drained by the deadline, the stream is incomplete.
        if ingestTask != nil {
            while !ingestDone && terminalError == nil && !Task.isCancelled && !isClosed && Date() < deadline {
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
            if Task.isCancelled || (isClosed && terminalError == nil) {
                closeInternal()
                throw CancellationError()
            }
            if !ingestDone && terminalError == nil {
                terminalError = CloudError(
                    code: "stream_incomplete",
                    message: "Realtime audio did not finish sending in time; falling back to saved recording.",
                    retryable: true
                )
            }
        }

        if let err = terminalError {
            closeInternal()
            throw err
        }
        if isClosed || Task.isCancelled {
            closeInternal()
            throw CancellationError()
        }
        guard isReady, let conn = connection else {
            closeInternal()
            throw CloudError(code: "stream_failed", message: "Realtime stream was not ready.", retryable: true)
        }

        await flushPendingChunks(force: true, deadline: deadline)
        if let err = terminalError {
            closeInternal()
            throw err
        }
        if isClosed || Task.isCancelled {
            closeInternal()
            throw CancellationError()
        }

        // Commit any unacknowledged audio that has speech in it, even when server VAD never reported
        // speech_started for it (the phrase onset was still arriving at release). Trailing silence alone
        // is not committed, so it does not wait on a transcript that never comes.
        let shouldCommit = (bytesSinceLastCommit >= Self.minChunkBytes24k
                && (speechActiveSinceCommit || voicedBytesSinceCommit >= Self.minChunkBytes24k))
            || (orderedItemIDs.isEmpty && totalAppendedBytes >= Self.minChunkBytes24k)
        if shouldCommit {
            waitingForManualCommitAck = true
            do {
                try await BoundedSend.run(
                    timeout: min(Self.sendTimeoutSeconds, deadline.timeIntervalSinceNow),
                    timeoutMessage: "Realtime commit send timed out."
                ) {
                    try await conn.sendText("{\"type\":\"input_audio_buffer.commit\"}")
                }
            } catch {
                closeInternal()
                try Task.checkCancellation()
                throw CloudError(code: "stream_incomplete", message: "Realtime commit failed.", retryable: true)
            }
        }

        // Acknowledgement and final transcript share the remaining release budget.
        while Date() < deadline && !Task.isCancelled {
            if terminalError == nil && isClosed { break }
            if !orderedItemIDs.isEmpty
                && !waitingForManualCommitAck
                && orderedItemIDs.allSatisfy({ completed[$0] != nil }) {
                break
            }
            if let err = terminalError {
                closeInternal()
                throw err
            }
            if orderedItemIDs.isEmpty && !waitingForManualCommitAck && !speechActiveSinceCommit {
                break
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }

        if terminalError == nil && (isClosed || Task.isCancelled) {
            closeInternal()
            throw CancellationError()
        }
        let stillWaitingAck = waitingForManualCommitAck
        closeInternal()
        if let err = terminalError {
            throw err
        }

        let allKnownCompleted = !orderedItemIDs.isEmpty && orderedItemIDs.allSatisfy({ completed[$0] != nil })
        if allKnownCompleted && !stillWaitingAck {
            let joined = orderedItemIDs
                .compactMap { completed[$0]?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            if !joined.isEmpty {
                let elapsed = max(1, Int(Date().timeIntervalSince(releaseStart) * 1000))
                return TranscriptionResult(text: joined, model: "\(model)+realtime", durationMS: elapsed)
            }
        }

        if let err = terminalError {
            throw err
        }
        if stillWaitingAck || !orderedItemIDs.allSatisfy({ completed[$0] != nil }) {
            throw CloudError(
                code: "stream_incomplete",
                message: "Realtime stream timed out; falling back to saved recording.",
                retryable: true
            )
        }

        throw CloudError(code: "no_speech", message: "No speech detected in recording.", retryable: false)
    }

    nonisolated func cancel() {
        Task { await self.closeInternal() }
    }

    // MARK: - Internals

    private func flushPendingChunks(force: Bool, deadline: Date? = nil) async {
        guard isReady, !isClosed, terminalError == nil, let conn = connection else { return }
        while !pending24kBytes.isEmpty {
            guard terminalError == nil else { break }
            if !force && pending24kBytes.count < Self.minChunkBytes24k {
                break
            }
            let sliceCount = min(Self.maxSliceBytes24k, pending24kBytes.count)
            let chunk = pending24kBytes.prefix(sliceCount)
            pending24kBytes.removeFirst(sliceCount)
            totalAppendedBytes += sliceCount
            bytesSinceLastCommit += sliceCount
            bytesSinceSpeechStopped += sliceCount
            let payload = "{\"type\":\"input_audio_buffer.append\",\"audio\":\"\(chunk.base64EncodedString())\"}"
            do {
                let remaining = deadline?.timeIntervalSinceNow ?? Self.sendTimeoutSeconds
                try await BoundedSend.run(
                    timeout: min(Self.sendTimeoutSeconds, remaining), timeoutMessage: "Realtime audio send timed out."
                ) {
                    try await conn.sendText(payload)
                }
            } catch {
                guard !isClosed, terminalError == nil else { return }
                terminalError = CloudError(
                    code: "stream_failed",
                    message: "Realtime send failed: \(error.localizedDescription)",
                    retryable: true
                )
                closeInternal()
                break
            }
        }
    }

    private func startIngestLoop() {
        ingestTask?.cancel()
        ingestTask = Task { [weak self] in
            guard let self else { return }
            for await chunk in self.chunkStream {
                await self.appendPCM16_16kHz(chunk)
            }
            await self.markIngestDone()
        }
    }

    private func markIngestDone() {
        ingestDone = true
    }

    /// Mean-square energy test on 16 kHz Int16 LE mono PCM.
    static func isVoiced(_ pcm16LE: Data) -> Bool {
        let sampleCount = pcm16LE.count / 2
        guard sampleCount > 0 else { return false }
        var sumSquares = 0.0
        pcm16LE.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: Int16.self) else { return }
            for i in 0..<sampleCount {
                let v = Double(Int16(littleEndian: base[i]))
                sumSquares += v * v
            }
        }
        return (sumSquares / Double(sampleCount)).squareRoot() >= voicedRMSFloor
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
                    await self?.recordDisconnectIfNeeded(error: error)
                    break
                }
            }
        }
    }

    private func recordDisconnectIfNeeded(error: Error) {
        guard !isClosed, terminalError == nil else { return }
        terminalError = CloudError(
            code: "stream_disconnected",
            message: "Realtime stream disconnected: \(error.localizedDescription)",
            retryable: true
        )
        closeInternal()
    }

    private func handleServerMessage(_ text: String) {
        guard !isClosed, let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else {
            return
        }

        switch type {
        case "input_audio_buffer.speech_started":
            speechActiveSinceCommit = true

        case "input_audio_buffer.speech_stopped":
            bytesSinceSpeechStopped = 0
            voicedBytesSinceSpeechStopped = 0

        case "input_audio_buffer.committed":
            speechActiveSinceCommit = false
            // Keep audio sent after the committed phrase ended: it belongs to the next phrase.
            bytesSinceLastCommit = bytesSinceSpeechStopped
            voicedBytesSinceCommit = voicedBytesSinceSpeechStopped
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

        case "error", "conversation.item.input_audio_transcription.failed":
            let errObj = json["error"] as? [String: Any]
            let code = errObj?["code"] as? String ?? "stream_error"
            if code == "input_audio_buffer_commit_empty" {
                waitingForManualCommitAck = false
                return
            }
            let message = errObj?["message"] as? String ?? "Realtime transcription error."
            terminalError = CloudError(code: code, message: message, retryable: true)
            closeInternal()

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
        contextHint.isEmpty ? "" : "Context: " + String(contextHint.prefix(350))
    }

    private func closeInternal() {
        isClosed = true
        isReady = false
        chunkContinuation.finish()
        ingestTask?.cancel()
        ingestTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        connection?.close()
        connection = nil
    }
}
