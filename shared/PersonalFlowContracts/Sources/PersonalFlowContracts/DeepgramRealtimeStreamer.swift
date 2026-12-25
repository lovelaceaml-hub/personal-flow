import Foundation
import Network

/// A part of a sentence with its place in the stream, in seconds. An unfinished one is replaced by the next.
struct HeardPiece: Equatable, Sendable {
    var text: String
    var start: Double
    var end: Double
    var isFinal: Bool
}

/// Streams 16 kHz mono PCM16 audio over Deepgram's Nova-3 WebSocket (`/v1/listen`)
/// for sub-300 ms live captions and post-release transcription.
actor DeepgramRealtimeStreamer: RealtimeTranscriptionStreamer {
    private let apiKey: String
    private let model: String
    private let vocabularyHint: String
    private let factory: any RealtimeWebSocketFactory
    private let onPartialTranscript: (@Sendable (String) -> Void)?
    private let meeting: Meeting?

    /// For a stream that may last for hours: it reports every piece by itself and keeps no text.
    struct Meeting: Sendable {
        var onPiece: @Sendable (HeardPiece) -> Void
        /// The stream ended by itself. Called once.
        var onStop: @Sendable (CloudError) -> Void
        /// How often the connection is asked whether it still lives. A dead one can look open for minutes.
        var pingSeconds: TimeInterval = 10
        var answerSeconds: TimeInterval = 10
        /// Returns when Low Data Mode is on. iOS may leave a connection open that was there before.
        var lowDataMode: @Sendable () async -> Void = {
            for await path in NWPathMonitor() where path.isConstrained { return }
        }
    }

    private var connection: (any RealtimeWebSocketConnection)?
    private var receiveTask: Task<Void, Never>?
    private var ingestTask: Task<Void, Never>?
    /// They end the stream of a meeting when its connection is dead or not wanted any more.
    private var watchers: [Task<Void, Never>] = []
    private let chunkContinuation: AsyncStream<Data>.Continuation
    private let chunkStream: AsyncStream<Data>
    nonisolated let intake: SoundIntake

    private var isClosed = false
    private var finishRequested = false
    /// Set only when Deepgram confirms the end of the stream (Metadata after CloseStream).
    private var serverFinished = false
    private var ingestDone = false
    /// The finished sentences when every voice is wanted. They only grow, so no answer goes through all of them again.
    private var finalText = ""
    /// The same with their words, only when distant voices are left out: every answer decides about all words again.
    private var finalizedSegments: [Segment] = []
    private var currentInterim = Segment(text: "", words: [])
    /// Nil when every voice is wanted.
    private var nearVoice: NearVoice?
    private var lastPreview = ""
    private var terminalError: CloudError? {
        didSet { if oldValue == nil, let terminalError { meeting?.onStop(terminalError) } }
    }

    init(
        apiKey: String,
        model: String = "nova-3",
        vocabularyHint: String = "",
        nearVoiceOnly: Bool = false,
        unsentLimit: TimeInterval = DeepgramRealtimeStreamer.unsentLimit,
        meeting: Meeting? = nil,
        factory: any RealtimeWebSocketFactory = URLSessionRealtimeWebSocketFactory(),
        onPartialTranscript: (@Sendable (String) -> Void)? = nil
    ) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = model
        self.vocabularyHint = vocabularyHint
        self.nearVoice = nearVoiceOnly ? NearVoice() : nil
        self.intake = SoundIntake(seconds: unsentLimit)
        self.factory = factory
        self.meeting = meeting
        self.onPartialTranscript = onPartialTranscript
        // `intake` holds the limit. A bounded stream would discard sound without any error, which splices gaps into the text.
        let (stream, cont) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .unbounded)
        self.chunkStream = stream
        self.chunkContinuation = cont
    }

    /// How much sound may wait for the network, in seconds: about 6 MB. A connection that far behind will hardly
    /// catch up in the 4 seconds `finish` has, so the saved recording is transcribed instead.
    static let unsentLimit: TimeInterval = 180

    /// Thread-safe, ordered entry point for audio-tap callbacks.
    nonisolated func enqueuePCM16_16kHz(_ data: Data) {
        guard !data.isEmpty else { return }
        switch intake.take(data.count) {
        case .taken: break
        case .full: return
        case .becameFull:
            chunkContinuation.finish()
            Task { await self.giveUp(Self.tooSlow) }
            return
        }
        switch chunkContinuation.yield(data) {
        case .enqueued:
            intake.record(accepted: true)
        case .dropped, .terminated:
            // Once the ingest or receive side has failed, the buffer is closed: nothing accumulates.
            intake.sent(data.count)
            intake.record(accepted: false)
        @unknown default:
            intake.sent(data.count)
            intake.record(accepted: false)
        }
    }

    func start() async {
        guard !isClosed, !finishRequested, connection == nil else { return }
        guard !apiKey.isEmpty else {
            terminalError = CloudError(code: "unauthorized", message: "Add your Deepgram key in Settings.", retryable: false)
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
            terminalError = CloudError(code: "bad_request", message: "Live transcription could not start.", retryable: false)
            return
        }

        var req = URLRequest(url: url)
        req.setValue("Token \(apiKey)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 15
        // An hour of sound is about 115 MB. A meeting's live words can wait, a dictation's cannot.
        if meeting != nil { req.allowsConstrainedNetworkAccess = false }

        let conn = factory.connect(request: req)
        self.connection = conn

        receiveTask = Task { [weak self] in
            await self?.receiveLoop(conn: conn)
        }
        ingestTask = Task { [weak self] in
            await self?.ingestLoop(conn: conn)
        }
        if let meeting {
            watchers = [Task { [weak self] in
                await meeting.lowDataMode()
                if !Task.isCancelled { await self?.giveUp("Low Data Mode is on.") }
            }, Task { [weak self] in
                while !Task.isCancelled {
                    do {
                        try await Task.sleep(for: .seconds(meeting.pingSeconds))
                        try await BoundedSend.run(timeout: meeting.answerSeconds, timeoutMessage: Self.dropped) { try await conn.ping() }
                    } catch {
                        if !Task.isCancelled { await self?.giveUp(Self.dropped) }
                        return
                    }
                }
            }]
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
        // The task that says so may not have run yet, and the sound that did wait would look complete.
        if intake.isFull { giveUp(Self.tooSlow) }

        guard let conn = connection else {
            closeInternal()
            throw CloudError(code: "stream_unavailable", message: "Live transcription did not start.", retryable: true)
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
        let hasFinal = !finalText.isEmpty || !finalizedSegments.isEmpty
        let (text, leftOut) = heardText(finished: hasFinal, current: !hasFinal)
        closeInternal()

        guard completed else {
            throw Self.incomplete("Deepgram did not confirm the final transcript in time.")
        }
        if text.isEmpty {
            throw CloudError(code: "no_speech", message: "No speech was heard in this recording.", retryable: false)
        }

        let elapsed = max(1, Int(Date().timeIntervalSince(started) * 1000))
        return TranscriptionResult(text: text, model: "deepgram-\(model)\(leftOut > 0 ? "+near\(leftOut)" : "")+realtime", durationMS: elapsed)
    }

    private static let tooSlow = "The connection to Deepgram is too slow."
    private static let dropped = "The connection to Deepgram dropped."

    /// Nothing more is sent, and the stream counts as incomplete.
    private func giveUp(_ message: String) {
        guard !isClosed, terminalError == nil else { return }
        terminalError = CloudError(code: "network_unreachable", message: message, retryable: true)
        chunkContinuation.finish()
        ingestTask?.cancel()
        connection?.close()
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
            nearVoice?.add(chunk)
            do {
                try await conn.sendData(chunk)
                intake.sent(chunk.count)
            } catch {
                // A send failure is never silent, before or during finish: the stream is incomplete.
                if !isClosed && terminalError == nil {
                    // A refused connection fails here or in the receive loop, whichever is first.
                    terminalError = refusal(conn) ?? (finishRequested
                        ? Self.incomplete("Deepgram audio send failed during finish: \(error.localizedDescription)")
                        : CloudError(code: "network_unreachable", message: Self.dropped, retryable: true))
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
                    terminalError = refusal(conn) ?? (finishRequested
                        ? Self.incomplete("Deepgram WebSocket closed before the final transcript: \(error.localizedDescription)")
                        : CloudError(code: "network_unreachable", message: Self.dropped, retryable: true))
                }
                // A dead socket means no audio will be consumed, so stop buffering as well.
                chunkContinuation.finish()
                break
            }
        }
    }

    /// A wrong key, no credit or a request the service does not take. Another try would end the same way.
    private func refusal(_ conn: any RealtimeWebSocketConnection) -> CloudError? {
        // A dictation has its saved recording and tries nothing again, so it keeps the error it always had.
        guard meeting != nil, let status = conn.refusedStatus, (400...403).contains(status) else { return nil }
        return CloudError(code: status == 400 ? "bad_request" : "unauthorized", message: "Deepgram refused the connection.",
                          retryable: false, httpStatus: status)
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
        guard let best = alternatives?.first, let rawTranscript = best["transcript"] as? String else { return }
        let segment = Segment(text: rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines),
                              words: nearVoice == nil ? [] : Self.words(best["words"]))
        let isFinal = obj["is_final"] as? Bool ?? false
        if let meeting {
            let start = obj["start"] as? Double ?? 0
            return meeting.onPiece(HeardPiece(text: segment.text, start: start, end: start + (obj["duration"] as? Double ?? 0), isFinal: isFinal))
        }

        if isFinal {
            if !segment.text.isEmpty { keep(segment) }
            currentInterim = Segment(text: "", words: [])
        } else {
            currentInterim = segment
        }

        guard let onPartialTranscript else { return }
        let live = heardText(finished: true, current: true).text
        guard live != lastPreview else { return }
        lastPreview = live
        onPartialTranscript(live)
    }

    /// A piece of the answer. `words` is empty when they cannot be used to rebuild the text.
    private struct Segment {
        let text: String
        let words: [HeardWord]

        init(text: String, words: [HeardWord]) {
            self.text = text
            let same = words.map(\.text).joined(separator: " ") == text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            self.words = same ? words : []
        }
    }

    private static func words(_ raw: Any?) -> [HeardWord] {
        (raw as? [[String: Any]] ?? []).compactMap { word in
            guard let text = (word["punctuated_word"] ?? word["word"]) as? String,
                  let start = word["start"] as? Double, let end = word["end"] as? Double else { return nil }
            return HeardWord(text: text, start: start, end: end)
        }
    }

    private func keep(_ segment: Segment) {
        if nearVoice != nil { finalizedSegments.append(segment) } else { finalText += finalText.isEmpty ? segment.text : " " + segment.text }
    }

    /// What was heard, and how many words from a distant voice were left out.
    private func heardText(finished: Bool, current: Bool) -> (text: String, leftOut: Int) {
        if nearVoice != nil { return assembledText((finished ? finalizedSegments : []) + (current ? [currentInterim] : [])) }
        return ([finished ? finalText : "", current ? currentInterim.text : ""].filter { !$0.isEmpty }.joined(separator: " "), 0)
    }

    /// The text without words from a distant voice, and how many were left out. Every new answer
    /// decides again about all words, because the person may start to speak after the video did.
    private func assembledText(_ segments: [Segment]) -> (text: String, leftOut: Int) {
        let keeps = nearVoice?.keeps(segments.flatMap(\.words)) ?? []
        var next = 0, leftOut = 0
        let parts = segments.map { segment in
            let kept = keeps.isEmpty ? [] : keeps[next..<next + segment.words.count]
            next += segment.words.count
            guard kept.contains(false) else { return segment.text }
            leftOut += kept.count { !$0 }
            return zip(segment.words, kept).filter(\.1).map(\.0.text).joined(separator: " ")
        }
        let text = parts.filter { !$0.isEmpty }.joined(separator: " ")
        return (text.trimmingCharacters(in: .whitespacesAndNewlines), leftOut)
    }

    private func closeInternal() {
        isClosed = true
        chunkContinuation.finish()
        receiveTask?.cancel()
        receiveTask = nil
        ingestTask?.cancel()
        ingestTask = nil
        watchers.forEach { $0.cancel() }
        watchers = []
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
