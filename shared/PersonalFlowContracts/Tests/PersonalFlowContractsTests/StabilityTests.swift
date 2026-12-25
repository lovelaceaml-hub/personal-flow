import Foundation
import Testing
@testable import PersonalFlowContracts

final class FlakyKeychain: KeychainBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Data?
    private var failing = false

    init(_ config: CloudConfig? = nil) { stored = config.flatMap { try? JSONEncoder().encode($0) } }
    func setFailing(_ value: Bool) { lock.withLock { failing = value } }
    var config: CloudConfig? { lock.withLock { stored.flatMap { try? JSONDecoder().decode(CloudConfig.self, from: $0) } } }

    func readData(service: String, account: String, accessGroup: String?) throws -> Data? {
        try lock.withLock {
            if failing { throw KeychainVaultError.osStatus(-25308) }
            return stored
        }
    }
    func writeData(_ data: Data, service: String, account: String, accessGroup: String?) throws {
        lock.withLock { stored = data }
    }
}

final class ScriptedTransport: CloudHTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    private let reply: @Sendable (URLRequest) async throws -> HTTPResponse
    init(_ reply: @escaping @Sendable (URLRequest) async throws -> HTTPResponse) { self.reply = reply }
    var requests: [URLRequest] { lock.withLock { recorded } }
    func bodies(host: String) -> [[String: Any]] {
        requests.filter { $0.url?.host() == host }.compactMap {
            $0.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }
    }
    func send(_ request: URLRequest) async throws -> HTTPResponse {
        lock.withLock { recorded.append(request) }
        return try await reply(request)
    }
}

/// A made-up recording at one steady level. The default is loud enough to hold speech. Level 1 is below
/// what a voice reaches, for tests about silence.
func testWAV(seconds: Double, finished: Bool = true, level: UInt8 = 8) -> Data {
    let bytes = Int(seconds * 32_000)
    func u32(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(v).littleEndian) { Data($0) } }
    func u16(_ v: Int) -> Data { withUnsafeBytes(of: UInt16(v).littleEndian) { Data($0) } }
    var d = Data("RIFF".utf8)
    d += u32(finished ? 36 + bytes : 0)
    d += Data("WAVEfmt ".utf8) + u32(16) + u16(1) + u16(1) + u32(16_000) + u32(32_000) + u16(2) + u16(16)
    d += Data("data".utf8) + u32(finished ? bytes : 0) + Data(repeating: level, count: bytes)
    return d
}

@Suite("Stability")
struct StabilityTests {
    private func withCoordinator(
        _ config: CloudConfig, transport: ScriptedTransport,
        _ body: (DictationCoordinator, FlowDatabase, URL) async throws -> Void
    ) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pf-stability-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try FlowDatabase(rootDirectory: root)
        let audio = root.appendingPathComponent("capture.wav")
        try testWAV(seconds: 2).write(to: audio)
        let vault = KeychainVault(backend: FlakyKeychain(config), accessGroup: nil)
        try await body(DictationCoordinator(database: db, vault: vault, transport: transport), db, audio)
    }

    // MARK: Keys

    @Test("A Keychain read error can never replace stored keys with blanks")
    func readFailureKeepsKeys() throws {
        let backend = FlakyKeychain(CloudConfig(openAIKey: "keep"))
        let vault = KeychainVault(backend: backend, accessGroup: nil)
        backend.setFailing(true)
        #expect(vault.loadConfig().openAIKey.isEmpty)
        #expect(vault.isUnavailable)
        #expect(throws: KeychainVaultError.self) { try vault.updateConfig { $0.groqTurboEnabled = false } }
        #expect(backend.config?.openAIKey == "keep")

        backend.setFailing(false)
        #expect(vault.loadConfig().openAIKey.isEmpty, "The failed read stays cached, so the Keychain is not asked again and again.")
        let saved = try vault.updateConfig { $0.groqTurboEnabled = false }
        #expect(saved.openAIKey == "keep")
        #expect(!vault.isUnavailable)
        #expect(vault.loadConfig().openAIKey == "keep")
    }

    // MARK: Provider requests

    @Test("Claude requests send only fields the default models accept")
    func anthropicPayload() async throws {
        let transport = ScriptedTransport { _ in
            HTTPResponse(statusCode: 200, data: Data(#"{"content":[{"type":"text","text":"Hello there."}],"stop_reason":"end_turn"}"#.utf8))
        }
        let polisher = AnthropicPolisher(transport: transport)
        for model in ["claude-haiku-5-5", "claude-sonnet-5-5", "claude-haiku-4-5", "claude-opus-5-6"] {
            _ = try await polisher.rewriteSelection(
                instruction: "Fix", selection: "hello there", vocabularyHint: "",
                config: CloudConfig(anthropicKey: "k", anthropicCommandModel: model)
            )
        }
        let bodies = transport.bodies(host: "api.anthropic.com")
        #expect(bodies.count == 4)
        #expect(bodies.allSatisfy { $0["temperature"] == nil })
        #expect(bodies.map { ($0["thinking"] as? [String: Any])?["type"] as? String }
                == ["disabled", "between_tools", "disabled", nil])
    }

    @Test("OpenAI requests use its current token field, and Groq keeps the one it documents")
    func openAIPayload() async throws {
        let transport = ScriptedTransport { request in
            request.url?.host() == "api.groq.com"
                ? HTTPResponse(statusCode: 503, data: Data())
                : HTTPResponse(statusCode: 200, data: Data(#"{"choices":[{"message":{"content":"Hello."},"finish_reason":"stop"}]}"#.utf8))
        }
        _ = try await AnthropicPolisher(transport: transport).polishDictation(
            text: "um hello", tone: nil, vocabularyHint: "", context: nil,
            config: CloudConfig(openAIKey: "o", groqKey: "g")
        )
        let openAI = try #require(transport.bodies(host: "api.openai.com").first)
        #expect(openAI["max_tokens"] == nil)
        #expect(openAI["max_completion_tokens"] != nil)
        #expect(openAI["temperature"] == nil)
        #expect(openAI["reasoning_effort"] as? String == "low")
        #expect(try #require(transport.bodies(host: "api.groq.com").first)["max_tokens"] != nil)
    }

    @Test("One refused request does not switch Claude off or swap its model")
    func badRequestDoesNotTripBreaker() async throws {
        let transport = ScriptedTransport { _ in
            HTTPResponse(statusCode: 400, data: Data(#"{"error":{"message":"this model does not accept that field"}}"#.utf8))
        }
        let polisher = AnthropicPolisher(transport: transport)
        for _ in 0..<2 {
            _ = try? await polisher.rewriteSelection(
                instruction: "Fix", selection: "hello", vocabularyHint: "",
                config: CloudConfig(anthropicKey: "k", anthropicCommandModel: "claude-haiku-5-5")
            )
        }
        #expect(transport.bodies(host: "api.anthropic.com").compactMap { $0["model"] as? String }
                == ["claude-haiku-5-5", "claude-haiku-5-5"])
    }

    // MARK: Recordings are never stranded

    @Test("A provider refusal keeps the recording ready for Retry")
    func refusalIsRetryable() async throws {
        let refusing = ScriptedTransport { _ in HTTPResponse(statusCode: 400, data: Data()) }
        try await withCoordinator(CloudConfig(openAIKey: "o"), transport: refusing) { coordinator, db, audio in
            await #expect(throws: CloudError.self) {
                try await coordinator.processRecording(requestID: "a", audioURL: audio, source: .macDictation, durationMS: 2000)
            }
            let item = try #require(db.historyItem(id: "a"))
            #expect(item.state == .failedRetryable)
            #expect(item.canRetry)
            #expect(coordinator.automaticRetryItems().isEmpty, "A permanent failure waits for a tap.")
        }
    }

    @Test("Interrupting keeps the recording; cancelling does not offer it again")
    func interruptVersusCancel() async throws {
        let hanging = ScriptedTransport { _ in
            try await Task.sleep(for: .seconds(30))
            return HTTPResponse(statusCode: 200, data: Data())
        }
        try await withCoordinator(CloudConfig(openAIKey: "o"), transport: hanging) { coordinator, db, audio in
            for (id, interrupts) in [("interrupted", true), ("cancelled", false)] {
                let work = Task {
                    try await coordinator.processRecording(requestID: id, audioURL: audio, source: .iPhoneNote, durationMS: 2000)
                }
                while db.historyItem(id: id) == nil { try await Task.sleep(for: .milliseconds(5)) }
                if interrupts { coordinator.interrupt(requestID: id) }
                work.cancel()
                _ = await work.result
                let item = try #require(db.historyItem(id: id))
                #expect(item.state == (interrupts ? .failedRetryable : .cancelled))
                #expect(item.canRetry == interrupts)
            }
        }
    }

    @Test("Esc keeps the recording for Retry, before and during transcription, and never sends it unasked")
    func cancelKeepsRecording() async throws {
        let hanging = ScriptedTransport { _ in
            try await Task.sleep(for: .seconds(30))
            return HTTPResponse(statusCode: 200, data: Data())
        }
        try await withCoordinator(CloudConfig(openAIKey: "o"), transport: hanging) { coordinator, db, audio in
            func cancel(_ id: String, _ url: URL) throws -> Bool {
                try coordinator.cancelKeepingRecording(requestID: id, audioURL: url, source: .macDictation)
            }
            try testWAV(seconds: 5, finished: false).write(to: db.recordingsDirectory.appendingPathComponent("recording.wav"))
            #expect(try cancel("recording", db.recordingsDirectory.appendingPathComponent("recording.wav")))

            let work = Task {
                try await coordinator.processRecording(requestID: "sending", audioURL: audio, source: .macDictation, durationMS: 2000)
            }
            while db.historyItem(id: "sending") == nil { try await Task.sleep(for: .milliseconds(5)) }
            #expect(try cancel("sending", audio))
            work.cancel()
            _ = await work.result

            for id in ["recording", "sending"] {
                let item = try #require(db.historyItem(id: id))
                #expect(item.state == .cancelled)
                #expect(item.canRetry)
                #expect(!item.needsRetry, "He cancelled it, so it is not listed as a failure.")
                #expect(item.errorMessage?.contains("The Mac keeps the recording") == true)
                let name = try #require(item.audioRelPath)
                #expect(FileManager.default.fileExists(atPath: db.recordingsDirectory.appendingPathComponent(name).path))
            }
            #expect(db.historyItem(id: "recording")?.durationMS == 5000)
            #expect(coordinator.automaticRetryItems().isEmpty)

            let tap = audio.deletingLastPathComponent().appendingPathComponent("tap.wav")
            try testWAV(seconds: 0.1).write(to: tap)
            #expect(try !cancel("tap", tap))
            #expect(db.historyItem(id: "tap") == nil)
        }
    }

    @Test("A dictation cancelled with Esc can be retried")
    func retryAfterCancel() async throws {
        let transport = ScriptedTransport { _ in HTTPResponse(statusCode: 200, data: Self.deepgramReply) }
        try await withCoordinator(CloudConfig(deepgramKey: "d"), transport: transport) { coordinator, db, audio in
            #expect(try coordinator.cancelKeepingRecording(requestID: "c", audioURL: audio, source: .macDictation))
            let result = try await coordinator.retryFailedItem(id: "c")
            #expect(result.item.state == .delivered)
            #expect(result.item.errorCode == nil)
        }
    }

    @Test("Cancel in the keyboard keeps 3 seconds or more, sends nothing unasked, and Retry works")
    func keyboardCancel() async throws {
        let transport = ScriptedTransport { _ in HTTPResponse(statusCode: 200, data: Self.deepgramReply) }
        try await withCoordinator(CloudConfig(deepgramKey: "d"), transport: transport) { coordinator, db, _ in
            func cancel(_ id: String, _ seconds: Double) throws -> (DictationCoordinator.CancelledRecording, URL) {
                let url = db.recordingsDirectory.appendingPathComponent("\(id).wav")
                try testWAV(seconds: seconds).write(to: url)
                return (coordinator.cancelRecording(requestID: id, audioURL: url, seconds: seconds, source: .iPhoneKeyboard), url)
            }
            let (short, shortURL) = try cancel("short", 2.9)
            #expect(short == .dropped)
            #expect(db.historyItem(id: "short") == nil)
            #expect(!FileManager.default.fileExists(atPath: shortURL.path))

            let (long, longURL) = try cancel("long", 3)
            #expect(long == .kept)
            let item = try #require(db.historyItem(id: "long"))
            #expect(item.state == .cancelled && item.source == .iPhoneKeyboard && item.durationMS == 3000)
            #expect(item.canRetry && !item.needsRetry)
            #expect(item.errorMessage?.contains("The iPhone keeps the recording for 14 days") == true)
            #expect(FileManager.default.fileExists(atPath: longURL.path))
            #expect(coordinator.automaticRetryItems().isEmpty)
            #expect(transport.requests.isEmpty)

            let result = try await coordinator.retryFailedItem(id: "long")
            #expect(result.item.state == .delivered && result.item.errorCode == nil)
        }
    }

    @Test("Cancel after a failed attempt stops the app from sending it again")
    func cancelAfterFailure() async throws {
        let transport = ScriptedTransport { _ in HTTPResponse(statusCode: 500, data: Data()) }
        try await withCoordinator(CloudConfig(), transport: transport) { coordinator, db, audio in
            _ = try coordinator.saveForRetry(requestID: "f", audioURL: audio, source: .iPhoneKeyboard, code: "interrupted", message: "")
            _ = try coordinator.saveForRetry(requestID: "s", audioURL: audio, source: .iPhoneKeyboard, code: "interrupted", message: "")
            #expect(Set(coordinator.automaticRetryItems().map(\.id)) == ["f", "s"])
            #expect(coordinator.cancelRecording(requestID: "f", audioURL: audio, seconds: 3, source: .iPhoneKeyboard) == .kept)
            #expect(coordinator.cancelRecording(requestID: "s", audioURL: audio, seconds: 2, source: .iPhoneKeyboard) == .dropped)
            for id in ["f", "s"] {
                let item = try #require(db.historyItem(id: id))
                #expect(item.state == .cancelled && item.canRetry && !item.needsRetry)
            }
            // Late enough for the next try of anything that is still waiting for one.
            #expect(coordinator.automaticRetryItems(now: Date(timeIntervalSinceNow: 3600)).isEmpty)
        }
    }

    @Test("Cancel wins over a failure that arrives a moment later, and Retry still works", .timeLimit(.minutes(1)))
    func cancelBeforeFailure() async throws {
        let answers = Answers()
        let transport = ScriptedTransport { _ in
            while !answers.mayFail { try await Task.sleep(for: .milliseconds(5)) }
            return answers.works ? HTTPResponse(statusCode: 200, data: Self.deepgramReply) : HTTPResponse(statusCode: 500, data: Data())
        }
        try await withCoordinator(CloudConfig(deepgramKey: "d"), transport: transport) { coordinator, db, audio in
            let work = Task {
                try await coordinator.processRecording(requestID: "late", audioURL: audio, source: .iPhoneKeyboard, durationMS: 3000)
            }
            while transport.requests.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
            #expect(coordinator.cancelRecording(requestID: "late", audioURL: audio, seconds: 3, source: .iPhoneKeyboard) == .kept)
            answers.mayFail = true
            await #expect(throws: CancellationError.self) { try await work.value }
            let item = try #require(db.historyItem(id: "late"))
            #expect(item.state == .cancelled && item.canRetry && !item.needsRetry)
            #expect(coordinator.automaticRetryItems().isEmpty)

            answers.works = true
            #expect(try await coordinator.retryFailedItem(id: "late").item.state == .delivered)
        }
    }

    @Test("What stopped one attempt does not stop the next one")
    func oldReasonIsForgotten() async throws {
        let transport = ScriptedTransport { _ in HTTPResponse(statusCode: 200, data: Self.deepgramReply) }
        try await withCoordinator(CloudConfig(deepgramKey: "d"), transport: transport) { coordinator, _, audio in
            coordinator.interrupt(requestID: "again") // Its attempt had just ended, or had not begun.
            let result = try await coordinator.processRecording(requestID: "again", audioURL: audio, source: .macDictation, durationMS: 2000)
            #expect(result.item.state == .delivered)
        }
    }

    private final class Answers: @unchecked Sendable {
        private let lock = NSLock()
        private var state = (mayFail: false, works: false)
        var mayFail: Bool {
            get { lock.withLock { state.mayFail } }
            set { lock.withLock { state.mayFail = newValue } }
        }
        var works: Bool {
            get { lock.withLock { state.works } }
            set { lock.withLock { state.works = newValue } }
        }
    }

    @Test("A cancelled recording is deleted after 14 days")
    func cancelledAudioExpires() async throws {
        try await withDatabase { db in
            for (id, days) in [("older", 15.0), ("newer", 13.0)] {
                try testWAV(seconds: 3).write(to: db.recordingsDirectory.appendingPathComponent("\(id).wav"))
                try db.upsertHistory(HistoryItem(id: id, source: .iPhoneKeyboard, state: .cancelled, audioRelPath: "\(id).wav",
                                                 errorCode: HistoryItem.cancelledCode, createdAt: Date(timeIntervalSinceNow: -days * 86400)))
            }
            try db.runRetentionSweep()
            #expect(db.historyItem(id: "older")?.canRetry == false)
            #expect(db.historyItem(id: "newer")?.canRetry == true)
            let left = try FileManager.default.contentsOfDirectory(atPath: db.recordingsDirectory.path).filter { $0.hasSuffix(".wav") }
            #expect(left == ["newer.wav"])
        }
    }

    @Test("A capture that failed partway is saved for Retry, header and all")
    func partialCaptureIsSaved() async throws {
        let transport = ScriptedTransport { _ in HTTPResponse(statusCode: 500, data: Data()) }
        try await withCoordinator(CloudConfig(), transport: transport) { coordinator, db, audio in
            try testWAV(seconds: 3, finished: false).write(to: audio)
            let item = try #require(try coordinator.saveForRetry(
                requestID: "p", audioURL: audio, source: .iPhoneNote, code: "audio_interrupted", message: "Interrupted."
            ))
            #expect(item.durationMS == 3000)
            #expect(db.listRetryableHistory().map(\.id) == ["p"])

            let tap = audio.deletingLastPathComponent().appendingPathComponent("tap.wav")
            try testWAV(seconds: 0.1).write(to: tap)
            #expect(try coordinator.saveForRetry(requestID: "t", audioURL: tap, source: .iPhoneNote, code: "x", message: "") == nil)
        }
    }

    @Test("Zero grace recovers a recording interrupted a moment ago")
    func zeroGraceRecovery() async throws {
        let transport = ScriptedTransport { _ in HTTPResponse(statusCode: 500, data: Data()) }
        try await withCoordinator(CloudConfig(), transport: transport) { _, db, _ in
            try testWAV(seconds: 2, finished: false).write(to: db.recordingsDirectory.appendingPathComponent("orphan.wav"))
            try db.upsertHistory(HistoryItem(id: "row", source: .macDictation, state: .transcribing, audioRelPath: "row.wav"))
            try db.recoverInterruptedRecordings()
            #expect(db.listRetryableHistory().isEmpty)
            try db.recoverInterruptedRecordings(grace: 0)
            #expect(Set(db.listRetryableHistory().map(\.id)) == ["orphan", "row"])
        }
    }

    @Test("Automatic retries back off and stop after three tries")
    func automaticRetryBackoff() async throws {
        let transport = ScriptedTransport { _ in HTTPResponse(statusCode: 500, data: Data()) }
        try await withCoordinator(CloudConfig(), transport: transport) { coordinator, db, _ in
            try db.upsertHistory(HistoryItem(id: "n", source: .iPhoneKeyboard, state: .failedRetryable,
                                             audioRelPath: "n.wav", errorCode: "network_unreachable"))
            let start = Date()
            func due(_ seconds: Double) -> Int { coordinator.automaticRetryItems(now: start.addingTimeInterval(seconds)).count }
            #expect(due(0) == 1)
            #expect(due(30) == 0)
            #expect(due(61) == 1)
            #expect(due(62) == 0)
            #expect(due(400) == 1)
            #expect(due(100_000) == 0)
        }
    }

    @Test("History search reaches every retained row and treats wildcards as text")
    func historySearch() async throws {
        let transport = ScriptedTransport { _ in HTTPResponse(statusCode: 500, data: Data()) }
        try await withCoordinator(CloudConfig(), transport: transport) { _, db, _ in
            for i in 0..<300 {
                try db.upsertHistory(HistoryItem(id: "\(i)", source: .macDictation, state: .delivered,
                                                 deliveredText: i == 0 ? "Oldest at 50% off" : "row \(i)",
                                                 createdAt: Date(timeIntervalSince1970: Double(i))))
            }
            #expect(db.searchHistory("oldest").map(\.id) == ["0"])
            #expect(db.searchHistory("50%").map(\.id) == ["0"])
            #expect(db.searchHistory("r_w 1").isEmpty)
            // Every word, in any order.
            #expect(db.searchHistory("off oldest").map(\.id) == ["0"])
            #expect(db.searchHistory("oldest missing").isEmpty)
            #expect(db.searchHistory("  ").count == 250)
        }
    }

    // MARK: Speech services

    private static let deepgramReply = Data(#"{"results":{"channels":[{"alternatives":[{"transcript":"Call Sam.","confidence":0.9}]}]}}"#.utf8)

    /// A live stream that ends the way a test says.
    private final class EndedStream: RealtimeTranscriptionStreamer {
        let code: String
        init(_ code: String) { self.code = code }
        func start() async {}
        func enqueuePCM16_16kHz(_ data: Data) {}
        func finish(timeoutSeconds: TimeInterval) async throws -> TranscriptionResult {
            throw CloudError(code: code, message: "", retryable: false)
        }
        func cancel() {}
    }

    @Test("A Deepgram key alone can transcribe a saved recording")
    func deepgramSavedFile() async throws {
        let transport = ScriptedTransport { _ in HTTPResponse(statusCode: 200, data: Self.deepgramReply) }
        try await withCoordinator(CloudConfig(deepgramKey: "d"), transport: transport) { coordinator, _, audio in
            let result = try await coordinator.processRecording(requestID: "a", audioURL: audio, source: .macDictation, durationMS: 2000)
            #expect(result.text == "Call Sam.")
            let request = try #require(transport.requests.first)
            #expect(request.url?.host() == "api.deepgram.com")
            #expect(request.url?.query()?.contains("mip_opt_out=true") == true)
        }
    }

    @Test("Each configured speech service is tried, and the failure worth retrying is reported")
    func speechFallbackOrder() async throws {
        let transport = ScriptedTransport { request in
            HTTPResponse(statusCode: request.url?.host() == "api.groq.com" ? 429 : 401, data: Data())
        }
        let config = CloudConfig(openAIKey: "o", groqKey: "g", deepgramKey: "d")
        try await withCoordinator(config, transport: transport) { coordinator, db, audio in
            _ = try? await coordinator.processRecording(requestID: "a", audioURL: audio, source: .macDictation, durationMS: 2000)
            #expect(transport.requests.compactMap { $0.url?.host() } == ["api.groq.com", "api.openai.com", "api.deepgram.com"])
            #expect(db.historyItem(id: "a")?.errorCode == "rate_limited")
        }
    }

    @Test("Live silence is checked against the recording only when the recording holds sound")
    func secondOpinionOnSilence() async throws {
        let transport = ScriptedTransport { _ in HTTPResponse(statusCode: 200, data: Self.deepgramReply) }
        try await withCoordinator(CloudConfig(deepgramKey: "d"), transport: transport) { coordinator, db, audio in
            try testWAV(seconds: 2, level: 1).write(to: audio)
            await #expect(throws: CloudError.self) {
                try await coordinator.processRecording(requestID: "quiet", audioURL: audio, source: .macDictation,
                                                       durationMS: 2000, activeStreamer: EndedStream("no_speech"))
            }
            #expect(transport.requests.isEmpty)
            #expect(db.historyItem(id: "quiet")?.state == .cancelled)

            try testWAV(seconds: 2).write(to: audio)
            let heard = try await coordinator.processRecording(requestID: "loud", audioURL: audio, source: .macDictation,
                                                               durationMS: 2000, activeStreamer: EndedStream("no_speech"))
            #expect(heard.text == "Call Sam.")
        }
    }

    @Test("Status codes say what is wrong")
    func statusCodes() {
        let codes = [402, 408, 413, 429, 503].map { mapHTTPError(status: $0, data: Data(), provider: "X") }
        #expect(codes.map(\.code) == ["billing", "provider_unavailable", "too_large", "rate_limited", "provider_unavailable"])
        #expect(codes.map(\.retryable) == [false, true, false, true, true])
        // Cleanup and transforms fail with these words too, and send no recording.
        for status in [400, 401, 402, 408, 413, 422, 429, 500] {
            #expect(!mapHTTPError(status: status, data: Data(), provider: "X").message.contains("recording"))
        }
    }

    // MARK: Cleanup never holds words back

    @Test("Slow cleanup is dropped and the spoken words are delivered")
    func slowPolishDelivers() async throws {
        let said = "please call sam about the office lease and the new desks before friday"
        let transport = ScriptedTransport { request in
            if request.url?.host() == "api.deepgram.com" { return HTTPResponse(statusCode: 200, data: Data(#"{"results":{"channels":[{"alternatives":[{"transcript":"\#(said)"}]}]}}"#.utf8)) }
            try await Task.sleep(for: .seconds(30))
            return HTTPResponse(statusCode: 200, data: Data())
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pf-slow-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try FlowDatabase(rootDirectory: root)
        let audio = root.appendingPathComponent("a.wav")
        try testWAV(seconds: 2).write(to: audio)
        let vault = KeychainVault(backend: FlakyKeychain(CloudConfig(anthropicKey: "a", deepgramKey: "d")), accessGroup: nil)
        let coordinator = DictationCoordinator(database: db, vault: vault, transport: transport, polishLimit: { _ in 0.05 })
        let result = try await coordinator.processRecording(audioURL: audio, source: .macDictation, durationMS: 2000)
        #expect(result.text == said)
        #expect(result.item.state == .delivered)
        #expect(result.item.polishSkippedReason == "polish_timeout")
        #expect(result.styleNotice == "Kept your words. Automatic took too long.")
    }

    @Test("Groq is passed over for a while after it fails, unless nothing else is set up")
    func groqPause() async throws {
        let transport = ScriptedTransport { request in
            request.url?.host() == "api.groq.com"
                ? HTTPResponse(statusCode: 503, data: Data())
                : HTTPResponse(statusCode: 200, data: Data(#"{"content":[{"type":"text","text":"Hi."}]}"#.utf8))
        }
        let polisher = AnthropicPolisher(transport: transport)
        func polish(_ config: CloudConfig) async -> String? {
            do {
                return try await polisher.polishDictation(text: "um hi", tone: nil, vocabularyHint: "", context: nil, config: config).text
            } catch { return (error as? CloudError)?.code }
        }
        let both = CloudConfig(anthropicKey: "a", groqKey: "g")
        #expect(await polish(both) == "Hi.")
        #expect(await polish(both) == "Hi.")
        #expect(transport.bodies(host: "api.groq.com").count == 1)
        #expect(await polish(CloudConfig(groqKey: "g")) == "provider_unavailable")
        #expect(transport.bodies(host: "api.groq.com").count == 2)
    }

    @Test("A busy Claude is not asked first again for a while, and a refused text changes nothing", arguments: [(429, 1), (503, 1), (400, 2)])
    func claudePause(status: Int, asked: Int) async throws {
        let transport = ScriptedTransport { request in
            request.url?.host() == "api.anthropic.com"
                ? HTTPResponse(statusCode: status, data: Data())
                : HTTPResponse(statusCode: 200, data: Data(#"{"choices":[{"message":{"content":"Hi."},"finish_reason":"stop"}]}"#.utf8))
        }
        let polisher = AnthropicPolisher(transport: transport)
        for _ in 0..<2 {
            let answer = try await polisher.polishDictation(text: "um hi", tone: nil, vocabularyHint: "", context: nil,
                                                            config: CloudConfig(openAIKey: "o", anthropicKey: "a"))
            #expect(answer.text == "Hi.")
        }
        #expect(transport.bodies(host: "api.anthropic.com").count == asked)
    }

    // MARK: History and sync

    @Test("A retry keeps the pin and the original time")
    func retryKeepsPlace() async throws {
        let transport = ScriptedTransport { _ in HTTPResponse(statusCode: 200, data: Self.deepgramReply) }
        try await withCoordinator(CloudConfig(deepgramKey: "d"), transport: transport) { coordinator, db, audio in
            try FileManager.default.copyItem(at: audio, to: db.recordingsDirectory.appendingPathComponent("r.wav"))
            let made = Date(timeIntervalSinceNow: -5000)
            try db.upsertHistory(HistoryItem(id: "r", source: .macDictation, state: .failedRetryable, audioRelPath: "r.wav",
                                             durationMS: 2000, pinned: true, createdAt: made))
            let result = try await coordinator.retryFailedItem(id: "r")
            #expect(result.item.pinned)
            #expect(abs(result.item.createdAt.timeIntervalSince(made)) < 0.01)
            #expect(db.historyItem(id: "r")?.pinned == true)
        }
    }

    private func withDatabase(_ body: (FlowDatabase) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pf-db-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(try FlowDatabase(rootDirectory: root))
    }

    @Test("Deleting history or a note leaves none of its words behind")
    func deletionRemovesText() async throws {
        try await withDatabase { db in
            try db.upsertHistory(HistoryItem(id: "h", source: .macCommand, state: .delivered, rawText: "secret", polishedText: "secret",
                                             deliveredText: "secret", selectionOriginal: "secret"))
            try db.softDeleteHistory(id: "h")
            let row = try #require(db.historyItem(id: "h"))
            #expect(row.deletedAt != nil)
            #expect((row.rawText + row.polishedText + row.deliveredText + (row.selectionOriginal ?? "")).isEmpty)

            try db.upsertNote(QuickNote(id: "n", title: "secret", body: "secret", deletedAt: Date()))
            let note = try #require(db.listNotes(includeDeleted: true).first)
            #expect(note.title.isEmpty && note.body.isEmpty)
        }
    }

    @Test("A deletion of an old row stays long enough for other devices to hear about it")
    func oldRowTombstone() async throws {
        try await withDatabase { db in
            let old = Date(timeIntervalSinceNow: -60 * 86400)
            try db.upsertHistory(HistoryItem(id: "pinned", source: .macDictation, state: .delivered, pinned: true, createdAt: old))
            try db.softDeleteHistory(id: "pinned")
            try db.upsertHistory(HistoryItem(id: "gone", source: .macDictation, state: .delivered, pinned: true, createdAt: old, deletedAt: old))
            try db.upsertHistory(HistoryItem(id: "elsewhere", source: .iPhoneKeyboard, state: .failedRetryable, createdAt: old))
            try db.runRetentionSweep()
            #expect(db.listHistory(includeDeleted: true).map(\.id) == ["pinned"])
        }
    }

    @Test("An edit outranks what it replaced even when this clock is behind")
    func editBeatsFutureTimestamp() async throws {
        try await withDatabase { db in
            let ahead = Date(timeIntervalSinceNow: 3600)
            try db.upsertSnippet(SnippetEntry(id: "s", trigger: "sig", expansion: "old", updatedAt: ahead))
            try db.upsertSnippet(SnippetEntry(id: "s", trigger: "sig", expansion: "new"))
            let saved = try #require(db.listSnippets().first)
            #expect(saved.expansion == "new")
            #expect(saved.updatedAt > ahead)
        }
    }

    @Test("Keyboard rewrites count as edits, not dictated words")
    func rewritesAreEdits() async throws {
        try await withDatabase { db in
            try db.upsertHistory(HistoryItem(source: .iPhoneKeyboard, state: .delivered, selectionOriginal: "a b c", wordCount: 3))
            try db.upsertHistory(HistoryItem(source: .iPhoneKeyboard, state: .delivered, wordCount: 5))
            let stats = try db.insights(days: 7)
            #expect(stats.edits == 1)
            #expect(stats.dictations == 1)
            #expect(stats.words == 5)
        }
    }

    @Test("A refused rewrite was not used")
    func refusedIsNotUsed() async throws {
        try await withDatabase { db in
            for reason in [nil, StyleRefusal.number.rawValue] {
                var item = HistoryItem(source: .iPhoneKeyboard, state: .delivered, wordCount: 5)
                item.polishSkippedReason = reason
                try db.upsertHistory(item)
            }
            let stats = try db.insights(days: 7)
            #expect(stats.dictations == 2 && stats.skippedPolish == 1)
        }
    }

    @Test("A vault over 1 MB is read in full, from GitHub only, without the token")
    func truncatedVault() async throws {
        let key = EncryptedGistSync.generateAESKeyBase64()
        let vault = try EncryptedGistSync.encrypt(SyncSnapshot(notes: [QuickNote(id: "n", title: "t", body: "b")]), keyBase64: key)
        for (host, works) in [("gist.githubusercontent.com", true), ("example.com", false)] {
            let transport = ScriptedTransport { request in
                if request.httpMethod == "PATCH" { return HTTPResponse(statusCode: 200, data: Data("{}".utf8)) }
                if request.url?.host() != "api.github.com" { return HTTPResponse(statusCode: 200, data: vault) }
                let file: [String: Any] = ["content": "{", "truncated": true, "raw_url": "https://\(host)/raw"]
                return HTTPResponse(statusCode: 200, data: try JSONSerialization.data(
                    withJSONObject: ["files": [EncryptedGistSync.vaultFilename: file]]))
            }
            try await withDatabase { db in
                let config = CloudConfig(githubToken: "t", gistID: "g", gistAESKeyBase64: key)
                let result = try? await EncryptedGistSync(transport: transport).syncNow(database: db, config: config)
                #expect((result != nil) == works)
                #expect(db.listNotes().count == (works ? 1 : 0))
                let others = transport.requests.filter { $0.url?.host() != "api.github.com" }
                #expect(others.count == (works ? 1 : 0))
                #expect(others.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })
            }
        }
    }

    @Test("Expired history is not handed back by the vault")
    func expiredHistoryStaysGone() async throws {
        let old = Date(timeIntervalSinceNow: -40 * 86400)
        let snapshot = SyncSnapshot(recentHistory: [
            HistoryItem(id: "old", source: .macDictation, state: .delivered, createdAt: old),
            HistoryItem(id: "pinned", source: .macDictation, state: .delivered, pinned: true, createdAt: old),
            HistoryItem(id: "new", source: .macDictation, state: .delivered),
        ])
        #expect(snapshot.withoutExpiredHistory().recentHistory.map(\.id) == ["pinned", "new"])
    }

    @Test("A vault from a newer app says so instead of blaming the key")
    func newerVault() throws {
        let key = EncryptedGistSync.generateAESKeyBase64()
        let data = try EncryptedGistSync.encrypt(SyncSnapshot(schemaVersion: 9), keyBase64: key)
        do {
            _ = try EncryptedGistSync.decrypt(data, keyBase64: key)
            Issue.record("A newer vault was accepted.")
        } catch SyncError.unsupportedSchema(let version) { #expect(version == 9) }
    }

    @Test("One damaged meeting does not hide the others")
    func damagedMeeting() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pf-meet-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = MeetingArchive(directory: folder, profileID: UUID())
        let good = MeetingRecord(title: "Plan")
        try await archive.save(good)
        let saved = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.first { $0.pathExtension == "json" })
        try Data("{".utf8).write(to: saved.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString).json"))
        let found = try await archive.records()
        #expect(found.map(\.id) == [good.id])
    }
}

@Suite("Shared helpers both apps use")
struct SharedHelperTests {
    /// 16 kHz mono PCM16 whose header still says it is empty, as a crash leaves it.
    private func unfinishedWAV(seconds: Double) throws -> URL {
        func le<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        var wav = Data("RIFF".utf8) + le(UInt32(36)) + Data("WAVEfmt ".utf8) + le(UInt32(16))
        wav += le(UInt16(1)) + le(UInt16(1)) + le(UInt32(16_000)) + le(UInt32(32_000)) + le(UInt16(2)) + le(UInt16(16))
        wav += Data("data".utf8) + le(UInt32(0)) + Data(repeating: 1, count: Int(seconds * 32_000))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        try wav.write(to: url)
        return url
    }

    @Test("A meeting part cut off by a crash is repaired and measured")
    func repairsUnfinishedPart() throws {
        let url = try unfinishedWAV(seconds: 2)
        let empty = try unfinishedWAV(seconds: 0)
        defer { [url, empty].forEach { try? FileManager.default.removeItem(at: $0) } }
        #expect(WAVRepair.repairedSeconds(url) == 2)
        #expect(WAVRepair.repairIfUnfinished(url)?.repaired == false)
        #expect(WAVRepair.repairedSeconds(empty) == 0)
        #expect(WAVRepair.repairedSeconds(url.appendingPathExtension("missing")) == nil)
    }

    @Test("A word list keeps commas inside quotes and skips its header")
    func wordListCSV() throws {
        let words = try VocabEntry.parseCSV("wrong,correct\nflow bar,FlowBar\r\n\"smith, jones\",\"Smith, Jones\"\nAlderwick\n\n")
        #expect(words.map(\.wrong) == ["flow bar", "smith, jones", ""])
        #expect(words.map(\.correct) == ["FlowBar", "Smith, Jones", "Alderwick"])
        #expect(throws: (any Error).self) { try VocabEntry.parseCSV("\"never closed") }
    }

    @Test("Words offered for teaching have no repeats or punctuation")
    func teachableWords() {
        let item = HistoryItem(source: .macDictation, state: .delivered, rawText: "Hello, hello a world.", deliveredText: "World peace!")
        #expect(item.teachableWords == ["Hello", "world", "peace"])
    }
}
