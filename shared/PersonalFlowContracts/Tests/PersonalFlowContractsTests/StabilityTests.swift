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

func testWAV(seconds: Double, finished: Bool = true) -> Data {
    let bytes = Int(seconds * 32_000)
    func u32(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(v).littleEndian) { Data($0) } }
    func u16(_ v: Int) -> Data { withUnsafeBytes(of: UInt16(v).littleEndian) { Data($0) } }
    var d = Data("RIFF".utf8)
    d += u32(finished ? 36 + bytes : 0)
    d += Data("WAVEfmt ".utf8) + u32(16) + u16(1) + u16(1) + u32(16_000) + u32(32_000) + u16(2) + u16(16)
    d += Data("data".utf8) + u32(finished ? bytes : 0) + Data(repeating: 1, count: bytes)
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
        var blank = vault.loadConfig()
        #expect(blank.openAIKey.isEmpty)
        #expect(vault.isUnavailable)
        blank.groqTurboEnabled = false
        #expect(throws: KeychainVaultError.self) { try vault.saveConfig(blank) }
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
            #expect(db.searchHistory("  ").count == 250)
        }
    }
}
