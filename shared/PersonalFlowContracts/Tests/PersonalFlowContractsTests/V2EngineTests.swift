import Foundation
import Testing
@testable import PersonalFlowContracts

private final class MockKeychainBackend: KeychainBackend, @unchecked Sendable {
    private var storage: [String: Data] = [:]
    func readData(service: String, account: String, accessGroup: String?) throws -> Data? {
        storage["\(service)|\(account)|\(accessGroup ?? "")"]
    }
    func writeData(_ data: Data, service: String, account: String, accessGroup: String?) throws {
        storage["\(service)|\(account)|\(accessGroup ?? "")"] = data
    }
    func deleteData(service: String, account: String, accessGroup: String?) throws {
        storage.removeValue(forKey: "\(service)|\(account)|\(accessGroup ?? "")")
    }
}

private final class MockCloudHTTPTransport: CloudHTTPTransport, @unchecked Sendable {
    let handler: @Sendable (URLRequest) async throws -> HTTPResponse
    init(handler: @escaping @Sendable (URLRequest) async throws -> HTTPResponse) {
        self.handler = handler
    }
    func send(_ request: URLRequest) async throws -> HTTPResponse {
        try await handler(request)
    }
}

@Suite("PersonalFlow v2 Shared Engine")
struct V2EngineTests {

    @Test("Vocabulary respects boundaries, possessives, and deliberate casing")
    func vocabularyBoundariesAndCasing() {
        let pairs = [
            VocabEntry(wrong: "anse hong", correct: "Ahnsahnghong"),
            VocabEntry(wrong: "optimal medicine", correct: "OptimuMedicine"),
            VocabEntry(wrong: "teh", correct: "the"),
            VocabEntry(wrong: "cat", correct: "dog"),
        ]
        #expect(TextPipeline.applyVocabulary("category catalog cat", entries: pairs) == "category catalog dog")
        #expect(TextPipeline.applyVocabulary("Anse Hong's teachings", entries: pairs) == "Ahnsahnghong's teachings")
        #expect(TextPipeline.applyVocabulary("optimal medicine billing", entries: pairs) == "OptimuMedicine billing")
        #expect(TextPipeline.applyVocabulary("Teh cat sat", entries: pairs) == "The dog sat")
        #expect(TextPipeline.applyVocabulary("TEH", entries: pairs) == "THE")
    }

    @Test("Snippets shield from LLM, expand verbatim, and do not cascade")
    func snippetsShieldingAndSafety() {
        let snippets = [
            SnippetEntry(trigger: "insert my email", expansion: "alovelace144@gmail.com"),
            SnippetEntry(trigger: "price line", expansion: #"Total: $5 \ per unit"#),
            SnippetEntry(trigger: "alpha", expansion: "beta"),
            SnippetEntry(trigger: "beta", expansion: "gamma"),
        ]
        let shielded = TextPipeline.shieldSnippets("Send to INSERT MY EMAIL and price line.", snippets: snippets)
        #expect(shielded.text.contains("[[PF_SNIP_0]]"))
        #expect(!shielded.text.contains("alovelace144@gmail.com"))
        let restored = TextPipeline.restoreSnippets(shielded.text, tokens: shielded.tokens)
        #expect(restored == #"Send to alovelace144@gmail.com and Total: $5 \ per unit."#)
        #expect(TextPipeline.applySnippets("alpha", snippets: snippets) == "beta")
    }

    @Test("Newline commands match fallback behavior")
    func newlineCommands() {
        let raw = "First point. New line. Second point. New paragraph. Final thoughts go here."
        #expect(TextPipeline.applyNewlineCommands(raw) == "First point.\nSecond point.\n\nFinal thoughts go here.")
        #expect(TextPipeline.applyNewlineCommands("New line. Only sentence.") == "Only sentence.")
        #expect(TextPipeline.applyNewlineCommands("a new lineup of products") == "a new lineup of products")
    }

    @Test("Semantic guard blocks dropped URLs or dollar amounts without self-correction")
    func semanticGuard() {
        let raw = "Send $450 to https://example.com by Friday."
        let badPolish = "Send it by Friday."
        let res = TextPipeline.evaluateSemanticInvariant(rawDeterministic: raw, polishedCandidate: badPolish)
        #expect(res.triggered)
        #expect(res.safeText == raw)

        let corrected = "Meet on Tuesday no wait make that Wednesday for $450."
        let goodPolish = "Meet on Wednesday for $450."
        let res2 = TextPipeline.evaluateSemanticInvariant(rawDeterministic: corrected, polishedCandidate: goodPolish)
        #expect(!res2.triggered)
        #expect(res2.safeText == goodPolish)
    }

    @Test("Command guard separates REWRITE vs EXPANDING")
    func commandGuard() {
        let selection = "we need to reschedule the meeting because half the team is out on friday and the room is double booked anyway"
        let longPrompt = Array(repeating: "word", count: 350).joined(separator: " ")
        #expect(!TextPipeline.evaluateRewrite(selection: selection, instruction: "tighten", output: longPrompt, guard: .rewrite).ok)
        #expect(TextPipeline.evaluateRewrite(selection: selection, instruction: "expand", output: longPrompt, guard: .expanding).ok)
        #expect(TextPipeline.evaluateRewrite(selection: selection, instruction: "make this formal", output: "Make this formal", guard: .rewrite).reason == "echoed_instruction")
    }

    @Test("QR provisioning payload round-trips into KeychainVault")
    func qrAndKeychain() throws {
        let vault = KeychainVault(backend: MockKeychainBackend(), accessGroup: nil)
        let original = CloudConfig(
            openAIKey: "sk-oai-test",
            anthropicKey: "sk-ant-test",
            githubToken: "ghp_test",
            gistID: "gist123",
            gistAESKeyBase64: EncryptedGistSync.generateAESKeyBase64()
        )
        let qr = try QRProvisioningPayload(from: original).encodeToString()
        let decoded = try QRProvisioningPayload.decode(from: qr)
        let applied = decoded.applying(to: CloudConfig())
        try vault.saveConfig(applied)
        #expect(vault.loadConfig().openAIKey == "sk-oai-test")
        #expect(vault.loadConfig().anthropicKey == "sk-ant-test")
        #expect(vault.loadConfig().gistID == "gist123")
    }

    @Test("AES-256-GCM encryption rejects tampering and merges LWW snapshots")
    func encryptedSyncAndMerge() throws {
        let key = EncryptedGistSync.generateAESKeyBase64()
        let t1 = Date(timeIntervalSince1970: 1000)
        let t2 = Date(timeIntervalSince1970: 2000)

        let local = SyncSnapshot(
            vocabulary: [VocabEntry(id: "v1", wrong: "teh", correct: "the", updatedAt: t1)],
            notes: [QuickNote(id: "n1", title: "Local", body: "old", updatedAt: t1)]
        )
        let remote = SyncSnapshot(
            vocabulary: [VocabEntry(id: "v1", wrong: "teh", correct: "the", updatedAt: t1)],
            notes: [QuickNote(id: "n1", title: "Remote", body: "newer", updatedAt: t2)]
        )

        let encrypted = try EncryptedGistSync.encrypt(remote, keyBase64: key)
        let decrypted = try EncryptedGistSync.decrypt(encrypted, keyBase64: key)
        #expect(decrypted.notes.first?.body == "newer")

        let merged = EncryptedGistSync.merge(local: local, remote: decrypted)
        #expect(merged.notes.first?.body == "newer")

        var tampered = encrypted
        tampered[tampered.count - 5] ^= 0xFF
        #expect(throws: (any Error).self) {
            _ = try EncryptedGistSync.decrypt(tampered, keyBase64: key)
        }
    }

    @Test("FlowDatabase enforces 0700/0600 permissions, computes stats, and cleans retention")
    func databasePermissionsAndStats() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("pf-db-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let db = try FlowDatabase(rootDirectory: tmpDir)
        #if os(macOS)
        let dirAttrs = try FileManager.default.attributesOfItem(atPath: tmpDir.path)
        let dbAttrs = try FileManager.default.attributesOfItem(atPath: db.databaseURL.path)
        #expect((dirAttrs[.posixPermissions] as? Int) == 0o700)
        #expect((dbAttrs[.posixPermissions] as? Int) == 0o600)
        #endif

        let oldAudio = db.recordingsDirectory.appendingPathComponent("old.wav")
        try Data("wav".utf8).write(to: oldAudio)
        let oldDate = Date().addingTimeInterval(-20 * 86400)
        try db.upsertHistory(HistoryItem(
            id: "old-1",
            source: .macDictation,
            state: .delivered,
            rawText: "old text",
            polishedText: "Old text.",
            deliveredText: "Old text.",
            audioRelPath: "old.wav",
            durationMS: 3000,
            wordCount: 2,
            pinned: false,
            createdAt: oldDate,
            updatedAt: oldDate
        ))
        try db.upsertHistory(HistoryItem(
            id: "new-1",
            source: .macDictation,
            state: .delivered,
            rawText: "hello world from mac",
            polishedText: "Hello world from Mac.",
            deliveredText: "Hello world from Mac.",
            appName: "Notes",
            durationMS: 12000,
            wordCount: 30,
            pinned: false,
            createdAt: Date(),
            updatedAt: Date()
        ))

        try db.runRetentionSweep(audioDays: 14, historyDays: 30)
        #expect(!FileManager.default.fileExists(atPath: oldAudio.path))
        let stats = db.computeStats()
        #expect(stats.totalDictations == 2)
        #expect(stats.totalWords >= 32)
    }

    @Test("DictationCoordinator transcribes, fails over Anthropic->OpenAI, and saves Quick Notes")
    func coordinatorEndToEndFailover() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("pf-coord-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let db = try FlowDatabase(rootDirectory: tmpDir)
        let vault = KeychainVault(backend: MockKeychainBackend(), accessGroup: nil)
        try vault.saveConfig(CloudConfig(openAIKey: "sk-oai", anthropicKey: "sk-ant"))

        let wavURL = tmpDir.appendingPathComponent("sample.wav")
        try Data("RIFFdemo".utf8).write(to: wavURL)

        let transport = MockCloudHTTPTransport { req in
            let urlStr = req.url?.absoluteString ?? ""
            if urlStr.contains("/audio/transcriptions") {
                return HTTPResponse(statusCode: 200, data: Data(#"{"text":"um hello team let us ship this feature today"}"#.utf8))
            }
            if urlStr.contains("api.anthropic.com") {
                return HTTPResponse(statusCode: 503, data: Data(#"{"error":{"message":"overloaded"}}"#.utf8))
            }
            if urlStr.contains("/chat/completions") {
                return HTTPResponse(statusCode: 200, data: Data(#"{"choices":[{"message":{"content":"Hello team, let us ship this feature today."},"finish_reason":"stop"}]}"#.utf8))
            }
            return HTTPResponse(statusCode: 404, data: Data())
        }

        let coordinator = DictationCoordinator(database: db, vault: vault, transport: transport)
        let res = try await coordinator.processRecording(
            audioURL: wavURL,
            source: .macDictation,
            durationMS: 2500,
            saveToNotes: true
        )
        #expect(res.text == "Hello team, let us ship this feature today.")
        #expect(res.usedFallbackProvider)
        #expect(db.listNotes().count == 1)
    }
}
