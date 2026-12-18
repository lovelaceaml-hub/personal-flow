import Foundation
import os
import SQLite3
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
    @Test func keyboardSpellingProjectionMatchesRankedTerms() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try FlowDatabase(rootDirectory: root)
        let words = (0..<300).map { VocabEntry(wrong: "old\($0)", correct: "term\($0)") }
        try db.importVocabulary(words + [
            VocabEntry(wrong: "z", correct: "Zion", starred: true),
            VocabEntry(wrong: "gone", correct: "Deleted", starred: true, deletedAt: Date())
        ])
        let selected = db.preferredSpellings(limit: 256)
        #expect(selected == Array(db.listVocabulary().prefix(256).map(\.correct)))
        #expect(selected.first == "Zion")
        #expect(db.preferredSpellings(limit: 0).isEmpty)
    }

    @Test func pendingRecordingsRespectRetryStateOrderAndDeletion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try FlowDatabase(rootDirectory: root)
        let first = HistoryItem(source: .iPhoneKeyboard, state: .failedRetryable, audioRelPath: "one.wav",
                                createdAt: Date(timeIntervalSince1970: 10))
        var second = HistoryItem(source: .macNote, state: .failedRetryable, audioRelPath: "two.wav",
                                 createdAt: Date(timeIntervalSince1970: 11))
        try db.upsertHistory(first)
        try db.upsertHistory(second)
        try db.upsertHistory(HistoryItem(source: .macDictation, state: .failedRetryable))
        try db.upsertHistory(HistoryItem(source: .iPhoneNote, state: .failedRetryable,
                                         audioRelPath: "deleted.wav", deletedAt: Date()))
        #expect(db.listRetryableHistory(limit: 1).map(\.id) == [second.id])
        second.state = .delivered
        try db.upsertHistory(second)
        #expect(db.listRetryableHistory().map(\.id) == [first.id])
        try db.softDeleteHistory(id: first.id)
        #expect(db.listRetryableHistory().isEmpty)
    }

    @Test func readOnlyVaultRejectsChanges() throws {
        let config = CloudConfig(openAIKey: "fixture")
        let vault = KeychainVault(readOnly: config)
        #expect(throws: (any Error).self) { try vault.saveConfig(CloudConfig()) }
        #expect(try vault.loadConfigOrThrow() == config)
    }

    @Test func failedDictionaryImportRollsBackEveryEntry() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try FlowDatabase(rootDirectory: root)
        var handle: OpaquePointer?
        try #require(sqlite3_open(db.databaseURL.path, &handle) == SQLITE_OK)
        defer { sqlite3_close(handle) }
        let reject = "CREATE TRIGGER reject_term BEFORE INSERT ON vocabulary_items WHEN NEW.wrong='second' BEGIN SELECT RAISE(ABORT,'fixture'); END;"
        try #require(sqlite3_exec(handle, reject, nil, nil, nil) == SQLITE_OK)
        let words = [VocabEntry(wrong: "first", correct: "One"), VocabEntry(wrong: "second", correct: "Two")]
        #expect(throws: (any Error).self) { try db.importVocabulary(words) }
        #expect(db.listVocabulary().isEmpty)
        try #require(sqlite3_exec(handle, "DROP TRIGGER reject_term", nil, nil, nil) == SQLITE_OK)
        try db.importVocabulary(words)
        #expect(db.listVocabulary().map(\.correct) == ["One", "Two"])
    }

    @Test func transcriptionReadinessHonorsProviderSwitches() {
        var config = CloudConfig(deepgramKey: "test")
        #expect(config.hasAnyTranscriptionKey)
        config.realtimeStreamingEnabled = false
        #expect(!config.hasAnyTranscriptionKey)
        config.groqKey = "test"
        #expect(config.hasAnyTranscriptionKey)
        config.groqTurboEnabled = false
        #expect(!config.hasAnyTranscriptionKey)
    }

    @Test("Statistics use saved counts and count older transcripts with no metadata")
    func historyProjection() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try FlowDatabase(rootDirectory: root)
        try db.upsertHistory(HistoryItem(source: .macNote, state: .savedToNotes,
                                        deliveredText: "a separate note", durationMS: 40000))
        #expect(db.computeStats().totalDictations == 0)
        try db.upsertHistory(HistoryItem(source: .macDictation, state: .delivered,
                                        deliveredText: "one\ntwo\tthree", appName: "Drafts", durationMS: 15000))
        try db.upsertHistory(HistoryItem(source: .iPhoneKeyboard, state: .delivered,
                                        appName: "Notes", durationMS: 45000, wordCount: 120))
        try db.upsertHistory(HistoryItem(source: .macDictation, state: .failedRetryable, wordCount: 900))
        try db.upsertHistory(HistoryItem(source: .macDictation, state: .delivered, wordCount: 900, deletedAt: Date()))
        let stats = db.computeStats()
        #expect(stats.totalDictations == 2)
        #expect(stats.totalWords == 123)
        #expect(stats.averageWPM == 123)
        #expect(stats.topApps.map { $0.name } == ["Drafts", "Notes"])
        #expect(stats.streakDays == 1)
    }


    @Test("OpenAI file transcription uses its current model and multipart language field")
    func fileTranscriptionRequest() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        try Data([1, 2, 3, 4]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let transport = MockCloudHTTPTransport { request in
            let body = String(decoding: try #require(request.httpBody), as: UTF8.self)
            #expect(body.contains("name=\"model\"\r\n\r\ngpt-transcribe"))
            #expect(body.contains("name=\"languages[]\"\r\n\r\nen"))
            #expect(!body.contains("name=\"language\""))
            #expect(!body.contains("name=\"response_format\""))
            return HTTPResponse(statusCode: 200, data: Data(#"{"text":"A synthetic transcript.","languages":[{"code":"en"}]}"#.utf8))
        }
        let config = try JSONDecoder().decode(CloudConfig.self, from: Data(#"{"openAIKey":"test","openAIASRModel":"gpt-4o-transcribe"}"#.utf8))
        #expect(config.openAIASRModel == "gpt-4o-transcribe")
        let result = try await OpenAITranscriber(transport: transport).transcribeWithConfig(audioURL: file, config: config)
        #expect(result.model == "gpt-transcribe")
        #expect(result.text == "A synthetic transcript.")
    }

    @Test("A cancelled Groq transcription never tries OpenAI")
    func cancelledTranscriptionDoesNotFailOver() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        try Data([1, 2, 3, 4]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let transport = MockCloudHTTPTransport { request in
            #expect(request.url?.host == "api.groq.com")
            throw CancellationError()
        }
        await #expect(throws: CancellationError.self) {
            try await OpenAITranscriber(transport: transport).transcribeWithConfig(
                audioURL: file, config: CloudConfig(openAIKey: "test", groqKey: "test")
            )
        }
    }

    @Test("A Groq outage falls back to OpenAI for a saved recording")
    func groqTranscriptionFailover() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        try Data([1, 2, 3, 4]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let hosts = OSAllocatedUnfairLock(initialState: [String]())
        let transport = MockCloudHTTPTransport { request in
            let host = try #require(request.url?.host)
            hosts.withLock { $0.append(host) }
            if host == "api.groq.com" {
                return HTTPResponse(statusCode: 503, data: Data())
            }
            return HTTPResponse(statusCode: 200, data: Data(#"{"text":"Fallback transcript."}"#.utf8))
        }
        let result = try await OpenAITranscriber(transport: transport).transcribeWithConfig(
            audioURL: file, config: CloudConfig(openAIKey: "test", groqKey: "test")
        )
        #expect(hosts.withLock { $0 } == ["api.groq.com", "api.openai.com"])
        #expect(result.text == "Fallback transcript.")
    }

    @Test("An unavailable OpenAI command model retries on a supported model")
    func openAICommandFallback() async throws {
        let transport = MockCloudHTTPTransport { request in
            let body = try #require(request.httpBody)
            let fields = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
            if fields["model"] as? String == "gpt-6.1-terra" {
                return HTTPResponse(statusCode: 404, data: Data())
            }
            #expect(fields["model"] as? String == "gpt-6-luna")
            return HTTPResponse(statusCode: 200, data: Data(#"{"choices":[{"message":{"content":"A shorter version."},"finish_reason":"stop"}]}"#.utf8))
        }
        let config = CloudConfig(openAIKey: "test")
        let output = try await AnthropicPolisher(transport: transport).rewriteSelection(
            instruction: "Make this shorter", selection: "This is a longer version.", vocabularyHint: "", config: config
        )
        #expect(output.model == "gpt-6-luna")
    }

    @Test("OpenAI chat calls ask OpenAI not to store them; Groq never gets the field")
    func openAIStoreFalseOnlyForOpenAI() async throws {
        let stores = OSAllocatedUnfairLock(initialState: [String: String]())
        let transport = MockCloudHTTPTransport { request in
            let body = try #require(request.httpBody)
            let fields = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let store = fields["store"] == nil ? "absent" : ((fields["store"] as? Bool).map { $0 ? "true" : "false" } ?? "other")
            stores.withLock { $0[request.url?.host ?? "?"] = store }
            return HTTPResponse(statusCode: 200, data: Data(#"{"choices":[{"message":{"content":"Done."},"finish_reason":"stop"}]}"#.utf8))
        }
        _ = try await AnthropicPolisher(transport: transport).rewriteSelection(
            instruction: "Make this shorter", selection: "A longer version.", vocabularyHint: "", config: CloudConfig(openAIKey: "test")
        )
        _ = try await AnthropicPolisher(transport: transport).polishDictation(
            text: "um hello", tone: nil, vocabularyHint: "", context: nil,
            config: CloudConfig(groqKey: "gsk-test", groqTurboEnabled: true)
        )
        let result = stores.withLock { $0 }
        #expect(result["api.openai.com"] == "false")
        #expect(result["api.groq.com"] == "absent")
    }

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
            SnippetEntry(trigger: "insert my email", expansion: "private@example.org"),
            SnippetEntry(trigger: "price line", expansion: #"Total: $5 \ per unit"#),
            SnippetEntry(trigger: "alpha", expansion: "beta"),
            SnippetEntry(trigger: "beta", expansion: "gamma"),
        ]
        let shielded = TextPipeline.shieldSnippets("Send to INSERT MY EMAIL and price line.", snippets: snippets)
        #expect(shielded.text.contains("[[PF_SNIP_0]]"))
        #expect(!shielded.text.contains("private@example.org"))
        let restored = TextPipeline.restoreSnippets(shielded.text, tokens: shielded.tokens)
        #expect(restored == #"Send to private@example.org and Total: $5 \ per unit."#)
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

    @Test func vaultNeverExportsLocalRecordingPaths() throws {
        let key = EncryptedGistSync.generateAESKeyBase64()
        let item = HistoryItem(source: .macNote, state: .savedToNotes, deliveredText: "Note", audioRelPath: "local.wav")
        let snapshot = SyncSnapshot(recentHistory: [item])
        let data = try EncryptedGistSync.encrypt(snapshot, keyBase64: key)
        let read = try EncryptedGistSync.decrypt(data, keyBase64: key)
        #expect(read.recentHistory.first?.audioRelPath == nil)
        #expect(read.recentHistory.first?.deliveredText == "Note")
        #expect(snapshot.recentHistory.first?.audioRelPath == "local.wav")
    }

    @Test(arguments: [
        #"{"files":{}}"#,
        #"{"files":{"personal-flow-vault.json":{"content":"  "}}}"#,
        #"{"files":{"personal-flow-vault.json":{"content":"partial","truncated":true}}}"#
    ])
    func incompleteVaultDoesNotUpload(_ response: String) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try FlowDatabase(rootDirectory: root)
        let config = CloudConfig(githubToken: "test", gistID: "test", gistAESKeyBase64: EncryptedGistSync.generateAESKeyBase64())
        let transport = MockCloudHTTPTransport { request in
            #expect(request.httpMethod == "GET")
            return HTTPResponse(statusCode: 200, data: Data(response.utf8))
        }
        do {
            _ = try await EncryptedGistSync(transport: transport).syncNow(database: database, config: config)
            Issue.record("Incomplete vault was accepted")
        } catch SyncError.incompleteVault {}
        #expect(database.getSetting("last_sync_at") == nil)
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

    @Test("Cancelling while polishing keeps dictation out of Quick Notes")
    func cancelWhilePolishing() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try FlowDatabase(rootDirectory: root)
        let vault = KeychainVault(backend: MockKeychainBackend(), accessGroup: nil)
        try vault.saveConfig(CloudConfig(openAIKey: "test"))
        let recording = root.appendingPathComponent("synthetic.wav")
        try Data("RIFFdemo".utf8).write(to: recording)

        let transport = MockCloudHTTPTransport { request in
            if request.url?.path == "/v1/audio/transcriptions" {
                return HTTPResponse(statusCode: 200, data: Data(#"{"text":"um hello team let us ship this feature today"}"#.utf8))
            }
            #expect(request.url?.path == "/v1/chat/completions")
            throw CancellationError()
        }
        let coordinator = DictationCoordinator(database: database, vault: vault, transport: transport)
        let requestID = UUID().uuidString
        await #expect(throws: CancellationError.self) {
            try await coordinator.processRecording(
                requestID: requestID, audioURL: recording, source: .macDictation,
                durationMS: 2500, saveToNotes: true
            )
        }
        #expect(database.historyItem(id: requestID)?.state == .cancelled)
        #expect(database.historyItem(id: requestID)?.deliveredText == "")
        #expect(database.listNotes().isEmpty)
    }

    @Test("A completed Deepgram stream does not upload its recording to OpenAI")
    func deepgramSuccessHasNoSecondaryTranscription() async throws {
        final class FinishedStream: RealtimeTranscriptionStreamer {
            func start() async {}
            func enqueuePCM16_16kHz(_ data: Data) {}
            func finish(timeoutSeconds: TimeInterval) async throws -> TranscriptionResult {
                TranscriptionResult(text: "Hello.", model: "deepgram-nova-3+realtime", durationMS: 75)
            }
            func cancel() {}
        }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try FlowDatabase(rootDirectory: root)
        let vault = KeychainVault(backend: MockKeychainBackend(), accessGroup: nil)
        try vault.saveConfig(CloudConfig(openAIKey: "test"))
        let recording = root.appendingPathComponent("synthetic.wav")
        try Data("RIFFdemo".utf8).write(to: recording)
        let transport = MockCloudHTTPTransport { request in
            #expect(request.url?.path != "/v1/audio/transcriptions")
            return HTTPResponse(statusCode: 200, data: Data(#"{"choices":[{"message":{"content":"Hello."},"finish_reason":"stop"}]}"#.utf8))
        }
        let coordinator = DictationCoordinator(database: database, vault: vault, transport: transport)
        let result = try await coordinator.processRecording(
            audioURL: recording, source: .macDictation, durationMS: 2500, activeStreamer: FinishedStream()
        )
        #expect(result.item.asrModel == "deepgram-nova-3+realtime")
    }

    @Test("A finishing retry cannot restore deleted history or create a note")
    func finishingRetryRespectsDeletion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let worker = try FlowDatabase(rootDirectory: root)
        let editor = try FlowDatabase(rootDirectory: root)
        var item = HistoryItem(id: "recording", source: .macNote, state: .failedRetryable, audioRelPath: "test.wav")
        try worker.savePipelineHistory(item)
        try editor.softDeleteHistory(id: item.id)

        item.state = .savedToNotes
        item.deliveredText = "Discarded text"
        let note = QuickNote(id: item.id, title: "Discarded", body: item.deliveredText)
        #expect(throws: CancellationError.self) { try worker.savePipelineHistory(item, note: note) }
        #expect(worker.historyItem(id: item.id)?.deletedAt != nil)
        #expect(worker.historyItem(id: item.id)?.audioRelPath == nil)
        #expect(worker.listNotes().isEmpty)
    }

    @Test("A failed note insert rolls back the history save")
    func quickNoteCommitIsAtomic() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try FlowDatabase(rootDirectory: root)
        var connection: OpaquePointer?
        defer { sqlite3_close(connection) }
        try #require(sqlite3_open(database.databaseURL.path, &connection) == SQLITE_OK)
        let trigger = """
            CREATE TRIGGER block_note BEFORE INSERT ON quick_notes
            BEGIN SELECT RAISE(ABORT, 'test write failure'); END;
            """
        try #require(sqlite3_exec(connection, trigger, nil, nil, nil) == SQLITE_OK)

        var item = HistoryItem(id: "recording", source: .macNote, state: .polishing)
        try database.savePipelineHistory(item)
        item.state = .savedToNotes
        item.deliveredText = "Synthetic note"
        let note = QuickNote(id: item.id, title: "Synthetic", body: item.deliveredText)

        #expect(throws: FlowDatabaseError.self) { try database.savePipelineHistory(item, note: note) }
        #expect(database.historyItem(id: item.id)?.state == .polishing)
        #expect(database.historyItem(id: item.id)?.deliveredText == "")
        #expect(database.listNotes().isEmpty)
    }

    @Test("Sync imports retain an edit made after the remote snapshot")
    func staleSyncRowsNeverReplaceLocalChanges() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try FlowDatabase(rootDirectory: root)
        let older = Date(timeIntervalSince1970: 100)
        let newer = older.addingTimeInterval(1)
        let remote = VocabEntry(id: "vocab", wrong: "heard", correct: "old", updatedAt: older)
        let local = VocabEntry(id: remote.id, wrong: remote.wrong, correct: "new", updatedAt: newer)
        try database.upsertVocabulary(local)
        try database.upsertVocabulary(remote, onlyIfNewer: true)
        #expect(database.listVocabulary().first(where: { $0.id == remote.id })?.correct == "new")

        let remoteNote = QuickNote(id: "note", title: "Old", body: "Old", updatedAt: older)
        let deleted = QuickNote(id: remoteNote.id, title: "Local", body: "", updatedAt: newer, deletedAt: newer)
        try database.upsertNote(deleted)
        try database.upsertNote(remoteNote, onlyIfNewer: true)
        #expect(database.listNotes().isEmpty)
    }

    @Test("An unchanged vault round-trip compares equal at stored timestamp precision")
    func unchangedVaultDoesNotNeedUpload() throws {
        let timestamp = Date(timeIntervalSince1970: 1_800_000_000.1234567)
        let snapshot = SyncSnapshot(notes: [QuickNote(title: "Example", body: "Text", updatedAt: timestamp)])
        let key = EncryptedGistSync.generateAESKeyBase64()
        let envelope = try EncryptedGistSync.encrypt(snapshot, keyBase64: key)
        let remote = try EncryptedGistSync.decrypt(envelope, keyBase64: key)
        #expect(snapshot.contentEquals(remote))
        var edited = snapshot
        edited.notes[0].body = "Changed"
        #expect(!edited.contentEquals(remote))
    }

    @Test("Retention preserves an older recording during a fresh retry")
    func activeRetrySurvivesRetention() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let worker = try FlowDatabase(rootDirectory: root)
        let housekeeper = try FlowDatabase(rootDirectory: root)
        let recording = worker.recordingsDirectory.appendingPathComponent("retry.wav")
        try Data("RIFFdemo".utf8).write(to: recording)
        let item = HistoryItem(
            id: "retry", source: .macDictation, state: .transcribing, audioRelPath: "retry.wav",
            createdAt: Date().addingTimeInterval(-45 * 86400), updatedAt: Date()
        )
        try worker.savePipelineHistory(item)
        try housekeeper.runRetentionSweep()
        #expect(worker.historyItem(id: item.id)?.state == .transcribing)
        #expect(FileManager.default.fileExists(atPath: recording.path))
    }

    @Test("PCMResampler upsamples 16kHz Int16 mono to 24kHz cleanly")
    func pcmUpsample() {
        var input = Data()
        for sample: Int16 in [0, 300, 600, 900] {
            var le = sample.littleEndian
            withUnsafeBytes(of: &le) { input.append(contentsOf: $0) }
        }
        let out = PCMResampler.upsample16kTo24k(input)
        // 4 input samples (8 bytes) -> 6 output samples (12 bytes)
        #expect(out.count == 12)
        let samples: [Int16] = out.withUnsafeBytes { raw in
            let ptr = raw.bindMemory(to: Int16.self)
            return (0..<ptr.count).map { Int16(littleEndian: ptr[$0]) }
        }
        #expect(samples == [0, 100, 200, 600, 700, 800])
    }

    @Test("TextPipeline Smart Clean bypasses polish only on crisp Auto sentences")
    func smartCleanBypass() {
        #expect(TextPipeline.shouldSkipPolish("Let us meet at three today.", tone: nil) == "already_clean")
        #expect(TextPipeline.shouldSkipPolish("Hey um let us meet at three.", tone: nil) == nil)
        #expect(TextPipeline.shouldSkipPolish("Send the the report now.", tone: nil) == nil)
        #expect(TextPipeline.shouldSkipPolish("Meet Tuesday no wait Wednesday.", tone: nil) == nil)
        let workTone = ToneProfile(id: "work", name: "Work", instructions: "Formal")
        #expect(TextPipeline.shouldSkipPolish("Let us meet at three today.", tone: workTone) == nil)
    }

    @Test("CloudConfig & QRProvisioningPayload round-trip groqKey and realtimeStreamingEnabled")
    func qrConfigRoundTrip() throws {
        let original = CloudConfig(
            openAIKey: "sk-oai",
            anthropicKey: "sk-ant",
            groqKey: "gsk-groq",
            githubToken: "ghp-tok",
            gistID: "gist-123",
            gistAESKeyBase64: EncryptedGistSync.generateAESKeyBase64(),
            realtimeStreamingEnabled: true,
            groqTurboEnabled: true
        )
        let encoded = try QRProvisioningPayload(from: original).encodeToString()
        let decoded = try QRProvisioningPayload.decode(from: encoded)
        let applied = decoded.applying(to: CloudConfig())
        #expect(applied.groqKey == "gsk-groq")
        #expect(applied.realtimeStreamingEnabled == true)
        #expect(applied.openAIKey == "sk-oai")
    }

    @Test("OpenAIRealtimeStreamer emits deltas, assembles segments, and DictationCoordinator falls back on failure")
    func realtimeStreamerAndFallback() async throws {
        final class MockWSConn: RealtimeWebSocketConnection, @unchecked Sendable {
            private let lock = NSLock()
            private var outgoing: [String] = []
            private var incoming: [String]
            init(incoming: [String]) { self.incoming = incoming }
            func sendText(_ text: String) async throws {
                lock.withLock { outgoing.append(text) }
            }
            func receiveText() async throws -> String {
                while true {
                    let next: String? = lock.withLock {
                        incoming.isEmpty ? nil : incoming.removeFirst()
                    }
                    if let next { return next }
                    try await Task.sleep(nanoseconds: 10_000_000)
                }
            }
            func close() {}
        }
        struct MockFactory: RealtimeWebSocketFactory {
            let conn: MockWSConn
            func connect(request: URLRequest) -> any RealtimeWebSocketConnection { conn }
        }

        let conn = MockWSConn(incoming: [
            #"{"type":"session.created"}"#,
            #"{"type":"session.updated"}"#,
            #"{"type":"input_audio_buffer.committed","item_id":"item_1"}"#,
            #"{"type":"conversation.item.input_audio_transcription.delta","item_id":"item_1","delta":"Hello"}"#,
            #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"item_1","transcript":"Hello world."}"#,
        ])

        final class PartialBox: @unchecked Sendable {
            private let lock = NSLock()
            var values: [String] = []
            func append(_ v: String) { lock.withLock { values.append(v) } }
        }
        let box = PartialBox()
        let streamer = OpenAIRealtimeStreamer(
            apiKey: "sk-test",
            factory: MockFactory(conn: conn),
            onPartialTranscript: { box.append($0) }
        )
        await streamer.start()
        await streamer.appendPCM16_16kHz(Data(repeating: 1, count: 6400))
        let streamed = try await streamer.finish(timeoutSeconds: 1.0)
        #expect(streamed.text == "Hello world.")
        #expect(streamed.model.contains("realtime"))
        #expect(box.values.contains("Hello"))

        // Now verify DictationCoordinator falls back to REST if a streamer fails.
        struct FailingFactory: RealtimeWebSocketFactory {
            struct FailingConn: RealtimeWebSocketConnection {
                func sendText(_ text: String) async throws { throw URLError(.cannotConnectToHost) }
                func receiveText() async throws -> String { throw URLError(.cannotConnectToHost) }
                func close() {}
            }
            func connect(request: URLRequest) -> any RealtimeWebSocketConnection { FailingConn() }
        }
        let failingStreamer = OpenAIRealtimeStreamer(apiKey: "sk-test", factory: FailingFactory())
        await failingStreamer.start()

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("pf-fallback-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let db = try FlowDatabase(rootDirectory: tmpDir)
        let vault = KeychainVault(backend: MockKeychainBackend(), accessGroup: nil)
        try vault.saveConfig(CloudConfig(openAIKey: "sk-oai"))
        let wavURL = tmpDir.appendingPathComponent("fallback.wav")
        try Data("RIFFdemo".utf8).write(to: wavURL)
        let transport = MockCloudHTTPTransport { req in
            if req.url?.absoluteString.contains("/audio/transcriptions") == true {
                return HTTPResponse(statusCode: 200, data: Data(#"{"text":"Fallback worked very cleanly."}"#.utf8))
            }
            return HTTPResponse(statusCode: 200, data: Data(#"{"choices":[{"message":{"content":"Fallback worked very cleanly."},"finish_reason":"stop"}]}"#.utf8))
        }
        let coordinator = DictationCoordinator(database: db, vault: vault, transport: transport)
        let res = try await coordinator.processRecording(
            audioURL: wavURL,
            source: .macDictation,
            durationMS: 1500,
            activeStreamer: failingStreamer
        )
        #expect(res.text == "Fallback worked very cleanly.")
        #expect(res.item.polishSkippedReason == "already_clean")
    }

    @Test("CloudConfig upgrades claude-haiku-4-5 to claude-haiku-5-5 and FlowDatabase seeds smart app tones")
    func haiku55AndSeededAppTones() throws {
        let legacyJSON = #"{"openAIKey":"sk-oai","anthropicPolishModel":"claude-haiku-4-5"}"#
        let decoded = try JSONDecoder().decode(CloudConfig.self, from: Data(legacyJSON.utf8))
        #expect(decoded.anthropicPolishModel == "claude-haiku-5-5")

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("pf-tones-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let db = try FlowDatabase(rootDirectory: tmpDir)
        #expect(db.resolveTone(forBundleID: "com.apple.mail", overrideToneID: nil)?.id == "email")
        #expect(db.resolveTone(forBundleID: "com.apple.MobileSMS", overrideToneID: nil)?.id == "casual")
        #expect(db.resolveTone(forBundleID: "com.todesktop.230313mzl4w4u92", overrideToneID: nil)?.id == "technical")
    }

    @Test("TextPipeline spoken formatting commands and single-word edit detection")
    func spokenFormattingAndEditDetection() {
        #expect(TextPipeline.applySpokenFormattingCommands("Meet at two scratch that Meet at three.") == "Meet at three.")
        #expect(TextPipeline.applySpokenFormattingCommands("First item bullet point second item") == "First item\n- second item")
        #expect(TextPipeline.applySpokenFormattingCommands("Are you coming question mark") == "Are you coming?")
        #expect(TextPipeline.applySpokenFormattingCommands("Wait for a period of time.") == "Wait for a period of time.")

        let sub = TextPipeline.detectSingleWordCorrection(
            pasted: "Send the report to Jon today.",
            edited: "Send the report to John today."
        )
        #expect(sub?.wrong == "Jon")
        #expect(sub?.correct == "John")

        let merge = TextPipeline.detectSingleWordCorrection(
            pasted: "I work at optimal medicine.",
            edited: "I work at OptimuMedicine."
        )
        #expect(merge?.wrong == "optimal medicine")
        #expect(merge?.correct == "OptimuMedicine")

        let multiEdit = TextPipeline.detectSingleWordCorrection(
            pasted: "One two three four",
            edited: "Alpha beta gamma delta"
        )
        #expect(multiEdit == nil)

        // Consensus regressions: literal "scratch that", ASR-period "Scratch that.", semantic guard, similarity
        #expect(TextPipeline.applySpokenFormattingCommands("Please scratch that off the list.") == "Please scratch that off the list.")
        #expect(TextPipeline.applySpokenFormattingCommands("Meet at two. Scratch that. Meet at three.") == "Meet at three.")
        #expect(TextPipeline.detectSingleWordCorrection(pasted: "Please approve this.", edited: "Please reject this.") == nil)

        let workTone = ToneProfile(id: "work", name: "Work", instructions: "Formal")
        #expect(TextPipeline.shouldSkipPolish("Send it.", tone: workTone) == nil)
        #expect(TextPipeline.shouldSkipPolish("Meet Tuesday, no, wait, Wednesday.", tone: nil) == nil)

        let urlGuard = TextPipeline.evaluateSemanticInvariant(
            rawDeterministic: "Open https://example.com.",
            polishedCandidate: "Open https://example.com"
        )
        #expect(!urlGuard.triggered)

        let actuallyGuard = TextPipeline.evaluateSemanticInvariant(
            rawDeterministic: "Actually the total is $45.",
            polishedCandidate: "Actually, the total is $450."
        )
        #expect(actuallyGuard.triggered)

        let fixedDate = Date(timeIntervalSince1970: 100)
        let vocab = [VocabEntry(id: "1", wrong: "a", correct: "A", updatedAt: fixedDate)]
        let snapA = SyncSnapshot(exportedAt: Date(timeIntervalSince1970: 10), vocabulary: vocab)
        let snapB = SyncSnapshot(exportedAt: Date(timeIntervalSince1970: 999), vocabulary: vocab)
        #expect(snapA.contentEquals(snapB))
    }

    @Test("OpenAIRealtimeStreamer stalled commit ack throws stream_incomplete (never no_speech) and truncates polished output safely")
    func realtimeStalledCommitAndTruncatedPolish() async throws {
        final class StalledCommitConn: RealtimeWebSocketConnection, @unchecked Sendable {
            private let lock = NSLock()
            private var incoming = [
                #"{"type":"session.created"}"#,
                #"{"type":"session.updated"}"#,
            ]
            func sendText(_ text: String) async throws {}
            func receiveText() async throws -> String {
                while true {
                    let next: String? = lock.withLock { incoming.isEmpty ? nil : incoming.removeFirst() }
                    if let next { return next }
                    try await Task.sleep(nanoseconds: 15_000_000)
                }
            }
            func close() {}
        }
        struct StalledFactory: RealtimeWebSocketFactory {
            func connect(request: URLRequest) -> any RealtimeWebSocketConnection { StalledCommitConn() }
        }
        let streamer = OpenAIRealtimeStreamer(apiKey: "sk-test", factory: StalledFactory())
        await streamer.start()
        streamer.enqueuePCM16_16kHz(Data(repeating: 1, count: 6400))
        do {
            _ = try await streamer.finish(timeoutSeconds: 0.25)
            Issue.record("Expected stream_incomplete")
        } catch let err as CloudError {
            #expect(err.code == "stream_incomplete")
        }

        // Truncated polish must fall back to deterministic text and record reason "truncated".
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("pf-trunc-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let db = try FlowDatabase(rootDirectory: tmpDir)
        let vault = KeychainVault(backend: MockKeychainBackend(), accessGroup: nil)
        try vault.saveConfig(CloudConfig(openAIKey: "sk-oai"))
        let wavURL = tmpDir.appendingPathComponent("trunc.wav")
        try Data("RIFFdemo".utf8).write(to: wavURL)
        let transport = MockCloudHTTPTransport { req in
            if req.url?.absoluteString.contains("/audio/transcriptions") == true {
                return HTTPResponse(statusCode: 200, data: Data(#"{"text":"um hello team please review this entire contract carefully"}"#.utf8))
            }
            return HTTPResponse(statusCode: 200, data: Data(#"{"choices":[{"message":{"content":"Hello team"},"finish_reason":"length"}]}"#.utf8))
        }
        let coordinator = DictationCoordinator(database: db, vault: vault, transport: transport)
        let res = try await coordinator.processRecording(
            requestID: "req-note-1",
            audioURL: wavURL,
            source: .macDictation,
            durationMS: 2000,
            saveToNotes: true
        )
        #expect(res.item.polishSkippedReason == "truncated")
        #expect(!res.polished)
        #expect(db.listNotes().count == 1)
        #expect(db.listNotes().first?.id == "req-note-1")
        #expect(db.historyItem(id: "req-note-1") != nil)
    }

    @Test("persistAudioToDatabaseFolder does not delete source on case-insensitive APFS")
    func persistAudioDoesNotSelfDeleteOnCaseInsensitiveFS() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("pf-case-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let db = try FlowDatabase(rootDirectory: tmpDir)
        let vault = KeychainVault(backend: MockKeychainBackend(), accessGroup: nil)
        let coordinator = DictationCoordinator(database: db, vault: vault)

        let id = UUID()
        let wavURL = db.recordingsDirectory.appendingPathComponent("\(id.uuidString.uppercased()).wav")
        let payload = Data("RIFF-keep-me".utf8)
        try payload.write(to: wavURL)

        let rel = try coordinator.persistAudioToDatabaseFolder(
            requestID: id.uuidString.lowercased(),
            sourceURL: wavURL
        )
        let persistedURL = db.recordingsDirectory.appendingPathComponent(rel)
        #expect(FileManager.default.fileExists(atPath: persistedURL.path))
        #expect(try Data(contentsOf: persistedURL) == payload)
    }

    @Test("AnthropicPolisher circuit-breaks on 401/403 and falls back on 404")
    func anthropicPolisherCircuitBreakerAndModelFallback() async throws {
        final class Recorder: @unchecked Sendable {
            private let lock = NSLock()
            var anthropicCalls = 0
            var openAIModels: [String] = []
            var requestedAnthropicModels: [String] = []
            func recordAnthropicCall() { lock.lock(); anthropicCalls += 1; lock.unlock() }
            func recordOpenAIModel(_ m: String) { lock.lock(); openAIModels.append(m); lock.unlock() }
            func recordAnthropicModel(_ m: String) { lock.lock(); requestedAnthropicModels.append(m); lock.unlock() }
        }

        // 1. 401 trips circuit breaker so second call goes straight to OpenAI without hitting Anthropic.
        let rec1 = Recorder()
        let breakerTransport = MockCloudHTTPTransport { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("api.anthropic.com") {
                rec1.recordAnthropicCall()
                return HTTPResponse(statusCode: 401, data: Data(#"{"error":{"message":"invalid x-api-key"}}"#.utf8))
            }
            if let body = req.httpBody,
               let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
               let model = obj["model"] as? String {
                rec1.recordOpenAIModel(model)
            }
            return HTTPResponse(statusCode: 200, data: Data(#"{"choices":[{"message":{"content":"Cleaned sentence."},"finish_reason":"stop"}]}"#.utf8))
        }
        let polisher = AnthropicPolisher(transport: breakerTransport)
        let cfg = CloudConfig(openAIKey: "sk-oai", anthropicKey: "sk-ant")
        #expect(cfg.openAIFallbackPolishModel == "gpt-6-luna")
        #expect(cfg.anthropicCommandModel == "claude-sonnet-5-5")
        #expect(cfg.openAIFallbackCommandModel == "gpt-6.1-terra")

        let out1 = try await polisher.polishDictation(text: "um cleaned sentence", tone: nil, vocabularyHint: "", context: nil, config: cfg)
        let out2 = try await polisher.polishDictation(text: "um another sentence", tone: nil, vocabularyHint: "", context: nil, config: cfg)
        #expect(out1.usedFallbackProvider)
        #expect(out2.usedFallbackProvider)
        #expect(out2.model == "gpt-6-luna (failover)")
        #expect(rec1.anthropicCalls == 1)
        #expect(rec1.openAIModels == ["gpt-6-luna", "gpt-6-luna"])

        // 2. HTTP 404 on claude-haiku-5-5 falls back to claude-haiku-4-5 and caches the fallback.
        let rec2 = Recorder()
        let fallbackTransport = MockCloudHTTPTransport { req in
            if let body = req.httpBody,
               let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
               let model = obj["model"] as? String {
                rec2.recordAnthropicModel(model)
                if model == "claude-haiku-5-5" {
                    return HTTPResponse(statusCode: 404, data: Data(#"{"error":{"type":"not_found_error","message":"model: claude-haiku-5-5"}}"#.utf8))
                }
            }
            return HTTPResponse(statusCode: 200, data: Data(#"{"content":[{"type":"text","text":"Polished via 4.5."}],"stop_reason":"end_turn"}"#.utf8))
        }
        let fallbackPolisher = AnthropicPolisher(transport: fallbackTransport)
        let out3 = try await fallbackPolisher.polishDictation(text: "um test", tone: nil, vocabularyHint: "", context: nil, config: cfg)
        let out4 = try await fallbackPolisher.polishDictation(text: "um test two", tone: nil, vocabularyHint: "", context: nil, config: cfg)
        #expect(out3.model == "claude-haiku-4-5")
        #expect(out4.model == "claude-haiku-4-5")
        #expect(rec2.requestedAnthropicModels == ["claude-haiku-5-5", "claude-haiku-4-5", "claude-haiku-4-5"])
    }

    @Test("Smart Clean bypasses clean short sentences in technical and casual tones")
    func smartCleanBypassForLightTones() {
        let technical = ToneProfile(id: "technical", name: "Technical", instructions: "")
        let casual = ToneProfile(id: "casual", name: "Casual", instructions: "")
        let email = ToneProfile(id: "email", name: "Email", instructions: "")

        #expect(TextPipeline.shouldSkipPolish("Let us test this quick fix.", tone: technical) == "already_clean")
        #expect(TextPipeline.shouldSkipPolish("Sounds good to me.", tone: casual) == "already_clean")
        #expect(TextPipeline.shouldSkipPolish("Let us test this quick fix.", tone: email) == nil)
    }

    @Test("vocabularyHint excludes URLs, multiline snippets, and long sentences")
    func vocabularyHintFiltersSnippets() {
        let entries = [
            VocabEntry(wrong: "anthony", correct: "Anthony Lovelace"),
            VocabEntry(wrong: "ref", correct: "Use my referral link https://wisprflow.ai/r/TEST"),
            VocabEntry(wrong: "addr", correct: "175 E. Reno Ave\nLas Vegas NV 89119"),
            VocabEntry(wrong: "long", correct: "Organize these unstructured thoughts into a clear bulleted action plan"),
            VocabEntry(wrong: "lv", correct: "LV Zion")
        ]
        let hint = TextPipeline.vocabularyHint(entries)
        #expect(hint == "Anthony Lovelace, LV Zion")
    }

    @Test("CloudConfig and QRProvisioningPayload round-trip deepgramKey")
    func deepgramKeyRoundTrip() throws {
        let cfg = CloudConfig(openAIKey: "sk-oai", groqKey: "gsk-grq", deepgramKey: "dg-secret")
        #expect(cfg.hasDeepgramKey)
        let payload = QRProvisioningPayload(from: cfg)
        let encoded = try payload.encodeToString()
        let decoded = try QRProvisioningPayload.decode(from: encoded)
        let applied = decoded.applying(to: CloudConfig())
        #expect(applied.deepgramKey == "dg-secret")
        #expect(applied.groqKey == "gsk-grq")
    }

    @Test("AnthropicPolisher prefers Groq qwen/qwen3.8-27b with reasoning_effort none when groqKey is set")
    func groqTurboRunsBeforeAnthropic() async throws {
        final class HitBox: @unchecked Sendable {
            private let lock = NSLock()
            var urls: [String] = []
            var models: [String] = []
            var efforts: [String] = []
            func record(url: String, model: String?, effort: String?) {
                lock.lock()
                urls.append(url)
                if let model { models.append(model) }
                if let effort { efforts.append(effort) }
                lock.unlock()
            }
        }
        let box = HitBox()
        let transport = MockCloudHTTPTransport { req in
            let url = req.url?.absoluteString ?? ""
            var model: String?
            var effort: String?
            if let body = req.httpBody,
               let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
                model = obj["model"] as? String
                effort = obj["reasoning_effort"] as? String
            }
            box.record(url: url, model: model, effort: effort)
            return HTTPResponse(statusCode: 200, data: Data(#"{"choices":[{"message":{"content":"Fast Groq output."},"finish_reason":"stop"}]}"#.utf8))
        }
        let polisher = AnthropicPolisher(transport: transport)
        let cfg = CloudConfig(openAIKey: "sk-oai", anthropicKey: "sk-ant", groqKey: "gsk-grq", groqTurboEnabled: true)
        let out = try await polisher.polishDictation(text: "um fast groq output", tone: nil, vocabularyHint: "", context: nil, config: cfg)
        #expect(out.text == "Fast Groq output.")
        #expect(out.model == "qwen/qwen3.8-27b")
        #expect(!out.usedFallbackProvider)
        #expect(box.urls == ["https://api.groq.com/openai/v1/chat/completions"])
        #expect(box.models == ["qwen/qwen3.8-27b"])
        #expect(box.efforts == ["none"])
    }

    @Test("DeepgramRealtimeStreamer streams binary PCM16, emits partials, and finalizes")
    func deepgramRealtimeStreamerLifecycle() async throws {
        final class MockDGConn: RealtimeWebSocketConnection, @unchecked Sendable {
            private let lock = NSLock()
            var sentData: [Data] = []
            var sentTexts: [String] = []
            private var queue: [String] = [
                #"{"type":"Results","is_final":false,"from_finalize":false,"channel":{"alternatives":[{"transcript":"hello"}]}}"#,
                #"{"type":"Results","is_final":true,"from_finalize":false,"channel":{"alternatives":[{"transcript":"hello world"}]}}"#,
                #"{"type":"Results","is_final":true,"from_finalize":true,"channel":{"alternatives":[{"transcript":"today"}]}}"#
            ]
            // Deepgram sends Metadata only after CloseStream, and that Metadata is the end-of-stream marker.
            private var closeStreamSent = false
            private var metadataSent = false
            private func recordText(_ text: String) {
                lock.lock(); sentTexts.append(text); if text.contains("CloseStream") { closeStreamSent = true }; lock.unlock()
            }
            private func recordData(_ data: Data) {
                lock.lock(); sentData.append(data); lock.unlock()
            }
            func sendText(_ text: String) async throws {
                recordText(text)
            }
            func sendData(_ data: Data) async throws {
                recordData(data)
            }
            private func dequeueNext() -> String? {
                lock.lock()
                defer { lock.unlock() }
                if !queue.isEmpty { return queue.removeFirst() }
                if closeStreamSent && !metadataSent {
                    metadataSent = true
                    return #"{"type":"Metadata","request_id":"test-request"}"#
                }
                return nil
            }
            func receiveText() async throws -> String {
                while true {
                    if let next = dequeueNext() { return next }
                    try await Task.sleep(nanoseconds: 20_000_000)
                }
            }
            func close() {}
        }
        final class MockDGFactory: RealtimeWebSocketFactory, @unchecked Sendable {
            private let lock = NSLock()
            var lastRequest: URLRequest?
            let conn = MockDGConn()
            func connect(request: URLRequest) -> any RealtimeWebSocketConnection {
                lock.lock(); lastRequest = request; lock.unlock()
                return conn
            }
        }
        final class PartialBox: @unchecked Sendable {
            private let lock = NSLock()
            var partials: [String] = []
            func append(_ s: String) { lock.lock(); partials.append(s); lock.unlock() }
        }

        let factory = MockDGFactory()
        let box = PartialBox()
        let streamer = DeepgramRealtimeStreamer(
            apiKey: "dg-test-key",
            vocabularyHint: "Anthony Lovelace, LV Zion",
            factory: factory,
            onPartialTranscript: { box.append($0) }
        )

        await streamer.start()
        streamer.enqueuePCM16_16kHz(Data(repeating: 7, count: 3200))
        let res = try await streamer.finish(timeoutSeconds: 2.0)

        #expect(res.text == "hello world today")
        #expect(res.model == "deepgram-nova-3+realtime")
        #expect(factory.lastRequest?.value(forHTTPHeaderField: "Authorization") == "Token dg-test-key")
        let urlStr = factory.lastRequest?.url?.absoluteString ?? ""
        #expect(urlStr.contains("model=nova-3"))
        #expect(urlStr.contains("keyterm=Anthony"))
        #expect(!factory.conn.sentData.isEmpty)
        #expect(factory.conn.sentTexts.contains(where: { $0.contains("Finalize") }))
        #expect(factory.conn.sentTexts.contains(where: { $0.contains("CloseStream") }))
        #expect(box.partials.contains("hello"))
        #expect(box.partials.contains("hello world"))
    }
}
