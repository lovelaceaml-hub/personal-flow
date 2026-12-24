import Foundation
import Network
import os
import Testing
@testable import PersonalFlowContracts

@Suite("A silent service leaves time for the next one")
struct SilentServiceTests {
    private static let heard = HTTPResponse(statusCode: 200, data: Data(#"{"text":"Call Sam.","results":{"channels":[{"alternatives":[{"transcript":"Call Sam."}]}]}}"#.utf8))
    private static let all = CloudConfig(openAIKey: "o", groqKey: "g", deepgramKey: "d")

    private func withRecording<T>(_ body: (URL) async throws -> T) async throws -> T {
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent("pf-silent-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: audio) }
        try testWAV(seconds: 2).write(to: audio)
        return try await body(audio)
    }

    private func hosts(_ transport: ScriptedTransport) -> [String] { transport.requests.compactMap { $0.url?.host() } }

    @Test("The services share the time, and the last one is not hurried")
    func shares() async throws {
        let transport = ScriptedTransport { _ in throw URLError(.timedOut) }
        try await withRecording { audio in
            let transcriber = OpenAITranscriber(transport: transport)
            let error = await #expect(throws: CloudError.self) {
                try await transcriber.transcribeWithConfig(audioURL: audio, config: Self.all, silence: 60, deadline: .now + .seconds(31))
            }
            // Retry by itself depends on this code.
            #expect(error?.code == "network_unreachable")
        }
        let waits = transport.requests.map(\.timeoutInterval)
        #expect(hosts(transport) == ["api.groq.com", "api.openai.com", "api.deepgram.com"])
        #expect((9...10.4).contains(waits[0]))
        #expect((14...15.5).contains(waits[1]))
        #expect(waits[2] == 90)
    }

    @Test("A short dictation does not wait its whole share, and a late one still gives each service a moment")
    func shortAndLate() async throws {
        let transport = ScriptedTransport { _ in throw URLError(.timedOut) }
        try await withRecording { audio in
            for (silence, left) in [(8.2, 30), (8.2, -3)] {
                _ = try? await OpenAITranscriber(transport: transport)
                    .transcribeWithConfig(audioURL: audio, config: Self.all, silence: silence, deadline: .now + .seconds(left))
            }
        }
        #expect(transport.requests.map(\.timeoutInterval) == [8.2, 8.2, 90, 5, 5, 90])
    }

    @Test("A service that went silent is asked last for a while, and never left out")
    func askedLast() async throws {
        let transport = ScriptedTransport { request in
            if request.url?.host() == "api.groq.com" { throw URLError(.timedOut) }
            return Self.heard
        }
        try await withRecording { audio in
            let transcriber = OpenAITranscriber(transport: transport)
            for _ in 0..<2 {
                let result = try await transcriber.transcribeWithConfig(audioURL: audio, config: Self.all)
                #expect(result.text == "Call Sam.")
            }
            _ = try? await transcriber.transcribeWithConfig(audioURL: audio, config: CloudConfig(groqKey: "g"))
        }
        #expect(hosts(transport) == ["api.groq.com", "api.openai.com", "api.openai.com", "api.groq.com"])
    }

    @Test("A connection that fails at once does not change the order")
    func offlineKeepsOrder() async throws {
        let transport = ScriptedTransport { _ in throw URLError(.notConnectedToInternet) }
        try await withRecording { audio in
            let transcriber = OpenAITranscriber(transport: transport)
            for _ in 0..<2 { _ = try? await transcriber.transcribeWithConfig(audioURL: audio, config: Self.all) }
        }
        #expect(hosts(transport) == ["api.groq.com", "api.openai.com", "api.deepgram.com", "api.groq.com", "api.openai.com", "api.deepgram.com"])
    }

    /// Everything else here is told about the silence. This one lets the system find it out, on this computer only.
    @Test("A server that takes the recording and says nothing is given up on")
    func realSilence() async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        let queue = DispatchQueue(label: "silent-server")
        defer { listener.cancel() }
        let port: UInt16 = await withCheckedContinuation { ready in
            listener.newConnectionHandler = { connection in
                @Sendable func read() { connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { _, _, done, error in if !done, error == nil { read() } } }
                connection.start(queue: queue)
                read()
            }
            listener.stateUpdateHandler = {
                switch $0 {
                case .ready: ready.resume(returning: listener.port?.rawValue ?? 0)
                case .failed: ready.resume(returning: 0)
                default: break
                }
            }
            listener.start(queue: queue)
        }
        try #require(port != 0)
        let transport = ScriptedTransport { request in
            guard request.url?.host() == "api.groq.com" else { return Self.heard }
            var local = request
            local.url = URL(string: "http://127.0.0.1:\(port)/")
            return try await URLSessionCloudTransport().send(local)
        }
        try await withRecording { audio in
            let start = ContinuousClock.now
            let result = try await OpenAITranscriber(transport: transport).transcribeWithConfig(audioURL: audio, config: Self.all, silence: 1)
            #expect(result.text == "Call Sam.")
            #expect(ContinuousClock.now - start < .seconds(20), "Without a limit of its own it would take 90 seconds.")
        }
        #expect(hosts(transport) == ["api.groq.com", "api.openai.com"])
    }

    @Test("A slow service gets the rest of the time when the one behind it has a wrong key")
    func slowIsAskedAgain() async throws {
        let transport = ScriptedTransport { request in
            if request.url?.host() == "api.deepgram.com" { return HTTPResponse(statusCode: 401, data: Data()) }
            // Ready after 16 seconds.
            guard request.timeoutInterval > 16 else { throw URLError(.timedOut) }
            return Self.heard
        }
        try await withRecording { audio in
            let config = CloudConfig(openAIKey: "o", deepgramKey: "d")
            let transcriber = OpenAITranscriber(transport: transport)
            let result = try await transcriber.transcribeWithConfig(audioURL: audio, config: config, silence: 10, deadline: .now + .seconds(30))
            #expect(result.text == "Call Sam.")
            // Without clearly more time than it had, the failure is reported at once.
            await #expect(throws: CloudError.self) {
                try await OpenAITranscriber(transport: transport)
                    .transcribeWithConfig(audioURL: audio, config: config, silence: 10, deadline: .now + .seconds(6))
            }
        }
        #expect(hosts(transport) == ["api.openai.com", "api.deepgram.com", "api.openai.com", "api.openai.com", "api.deepgram.com"])
    }

    @Test("With three cleanup services a hanging Claude still leaves time for OpenAI, which is then asked before it",
          arguments: [false, true])
    func threeCleanups(groqHangs: Bool) async throws {
        do {
            let transport = ScriptedTransport { request in
                switch request.url?.host() {
                case "api.openai.com": return HTTPResponse(statusCode: 200, data: Data(#"{"choices":[{"message":{"content":"Hi."},"finish_reason":"stop"}]}"#.utf8))
                case "api.groq.com" where !groqHangs: return HTTPResponse(statusCode: 429, data: Data())
                default:
                    try await Task.sleep(for: .seconds(request.timeoutInterval))
                    throw URLError(.timedOut)
                }
            }
            let polisher = AnthropicPolisher(transport: transport)
            let answer = try await BoundedSend.run(timeout: 9, timeoutMessage: "Too late") {
                try await polisher.polishDictation(text: "um hi", tone: nil, vocabularyHint: "", context: nil,
                                                   config: CloudConfig(openAIKey: "o", anthropicKey: "a", groqKey: "g"), within: 9)
            }
            #expect(answer.text == "Hi.")
            #expect(hosts(transport) == ["api.groq.com", "api.anthropic.com", "api.openai.com"])
        }
    }

    @Test("When Claude hangs and OpenAI needs longer than what was left, the next text gets to OpenAI in time")
    func outageHealsItself() async throws {
        let hurried = OSAllocatedUnfairLock(initialState: true)
        let transport = ScriptedTransport { request in
            // OpenAI needs 3 seconds, which it does not have after Claude. Claude never answers.
            guard request.url?.host() == "api.openai.com", !hurried.withLock({ $0 }), request.timeoutInterval > 3 else { throw URLError(.timedOut) }
            return HTTPResponse(statusCode: 200, data: Data(#"{"choices":[{"message":{"content":"Hi."},"finish_reason":"stop"}]}"#.utf8))
        }
        let polisher = AnthropicPolisher(transport: transport)
        func polish() async throws -> String {
            try await polisher.polishDictation(text: "um hi", tone: nil, vocabularyHint: "", context: nil,
                                               config: CloudConfig(openAIKey: "o", anthropicKey: "a"), within: 6).text
        }
        await #expect(throws: CloudError.self) { _ = try await polish() }
        hurried.withLock { $0 = false }
        let text = try await polish()
        #expect(text == "Hi.")
        #expect(hosts(transport) == ["api.anthropic.com", "api.openai.com", "api.openai.com"])
        #expect((3.5...4).contains(try #require(transport.requests.last?.timeoutInterval)))
    }

    @Test("Claude is still asked when nobody else can answer")
    func noPauseWithoutAnother() async throws {
        let offline = OSAllocatedUnfairLock(initialState: true)
        let transport = ScriptedTransport { request in
            guard request.url?.host() == "api.anthropic.com" else { return HTTPResponse(statusCode: 401, data: Data()) }
            if offline.withLock({ $0 }) { throw URLError(.networkConnectionLost) }
            return HTTPResponse(statusCode: 200, data: Data(#"{"content":[{"type":"text","text":"Hi."}]}"#.utf8))
        }
        let polisher = AnthropicPolisher(transport: transport)
        func polish() async throws -> String {
            try await polisher.polishDictation(text: "um hi", tone: nil, vocabularyHint: "", context: nil,
                                               config: CloudConfig(openAIKey: "wrong", anthropicKey: "a"), within: 6).text
        }
        await #expect(throws: CloudError.self) { _ = try await polish() }
        offline.withLock { $0 = false }
        for _ in 0..<2 {
            let text = try await polish()
            #expect(text == "Hi.")
        }
        // Once Claude answers, it is asked first again.
        #expect(hosts(transport) == ["api.anthropic.com", "api.openai.com", "api.openai.com", "api.anthropic.com", "api.anthropic.com"])
    }

    @Test("Cleanup gives the first service most of the time, and passes over a silent one for a while")
    func cleanup() async throws {
        let transport = ScriptedTransport { request in
            guard request.url?.host() == "api.openai.com" else { throw URLError(.timedOut) }
            return HTTPResponse(statusCode: 200, data: Data(#"{"choices":[{"message":{"content":"Hi."},"finish_reason":"stop"}]}"#.utf8))
        }
        let polisher = AnthropicPolisher(transport: transport)
        func polish(_ config: CloudConfig) async throws -> String {
            try await polisher.polishDictation(text: "um hi", tone: nil, vocabularyHint: "", context: nil, config: config, within: 6).text
        }
        for _ in 0..<2 {
            let text = try await polish(CloudConfig(openAIKey: "o", anthropicKey: "a"))
            #expect(text == "Hi.")
        }
        #expect(hosts(transport) == ["api.anthropic.com", "api.openai.com", "api.openai.com"])
        #expect((3.5...4).contains(try #require(transport.requests.first?.timeoutInterval)))
        // Asked first now, with Claude behind it.
        #expect((3.5...4).contains(try #require(transport.requests.last?.timeoutInterval)))
        // Alone it has all the time there is.
        _ = try? await AnthropicPolisher(transport: transport)
            .polishDictation(text: "um hi", tone: nil, vocabularyHint: "", context: nil, config: CloudConfig(anthropicKey: "a"), within: 6)
        #expect(transport.requests.last?.timeoutInterval == 35)
    }
}

@Suite("Dictations share a sync")
struct SharedSyncTests {
    private let key = EncryptedGistSync.generateAESKeyBase64()

    private func withPhone(_ body: (Phone) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pf-shared-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(try Phone(root: root, key: key))
    }

    /// One library and one vault. Each coordinator is a new start of the app or the keyboard.
    private struct Phone {
        let database: FlowDatabase
        let gist: FakeGist
        let key: String
        private let audio: URL

        init(root: URL, key: String) throws {
            self.key = key
            database = try FlowDatabase(rootDirectory: root)
            gist = try FakeGist(EncryptedGistSync().exportLocalSnapshot(from: database), key: key)
            audio = root.appendingPathComponent("capture.wav")
            try testWAV(seconds: 2).write(to: audio)
        }

        func open(gap: TimeInterval = 300, online: @escaping @Sendable () -> Bool = { true }) -> DictationCoordinator {
            let config = CloudConfig(deepgramKey: "d", githubToken: "t", gistID: "g", gistAESKeyBase64: key)
            let transport = ScriptedTransport { [gist] request in
                guard request.url?.host() == "api.github.com" else {
                    return HTTPResponse(statusCode: 200, data: Data(#"{"results":{"channels":[{"alternatives":[{"transcript":"Call Sam."}]}]}}"#.utf8))
                }
                guard online() else { throw URLError(.notConnectedToInternet) }
                return try await gist.send(request)
            }
            return DictationCoordinator(database: database, vault: KeychainVault(readOnly: config), transport: transport,
                                        polishLimit: { _ in 1 }, dictationSyncGap: gap)
        }

        func dictate(_ id: String, with coordinator: DictationCoordinator) async throws {
            _ = try await coordinator.processRecording(requestID: id, audioURL: audio, source: .iPhoneKeyboard, durationMS: 2000)
        }

        var synced: Set<String> {
            get throws { Set(try EncryptedGistSync.decrypt(gist.data, keyBase64: key).recentHistory.filter { $0.deletedAt == nil }.map(\.id)) }
        }
    }

    private func settle(_ coordinator: DictationCoordinator) async throws {
        while coordinator.isSyncing { try await Task.sleep(for: .milliseconds(5)) }
    }

    private func wait(until done: () throws -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(20)
        while try !done(), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(5)) }
        let arrived = try done()
        #expect(arrived)
    }

    @Test("Ten dictations in a row make two uploads, and all ten arrive")
    func tenDictations() async throws {
        try await withPhone { phone in
            let app = phone.open()
            for index in 0..<10 {
                try await phone.dictate("d\(index)", with: app)
                try await settle(app)
            }
            #expect(phone.gist.uploads == 1)
            app.sendWaitingSync()
            try await settle(app)
            #expect(phone.gist.uploads == 2)
            #expect(try phone.synced == Set((0..<10).map { "d\($0)" }))
            // Nothing is waiting any more.
            app.sendWaitingSync()
            #expect(!app.isSyncing)
        }
    }

    @Test("The shared sync comes by itself")
    func comesByItself() async throws {
        try await withPhone { phone in
            let app = phone.open(gap: 0.5)
            try await phone.dictate("a", with: app)
            try await phone.dictate("b", with: app)
            try await wait { try phone.synced == ["a", "b"] }
        }
    }

    @Test("A deletion goes out at once and takes the waiting dictations along")
    func deletionDoesNotWait() async throws {
        try await withPhone { phone in
            let app = phone.open()
            try await phone.dictate("a", with: app)
            try await settle(app)
            try await phone.dictate("b", with: app)
            #expect(try phone.synced == ["a"])
            try phone.database.softDeleteHistory(id: "a")
            app.triggerBackgroundSync()
            try await settle(app)
            #expect(try phone.synced == ["b"])
            app.sendWaitingSync()
            #expect(!app.isSyncing)
        }
    }

    @Test("A keyboard closed right after a dictation loses nothing: the next one that opens sends it")
    func closedKeyboard() async throws {
        try await withPhone { phone in
            do {
                let closed = phone.open()
                try await phone.dictate("a", with: closed)
                try await settle(closed)
                try await phone.dictate("b", with: closed)
            }
            #expect(try phone.synced == ["a"])
            #expect(phone.database.historyItem(id: "b")?.deliveredText == "Call Sam.")
            let opened = phone.open(gap: 0.1)
            opened.syncUnsentDictations()
            try await wait { try phone.synced == ["a", "b"] }
        }
    }

    @Test("Opening the keyboard with nothing new does not sync")
    func nothingNew() async throws {
        try await withPhone { phone in
            try phone.database.setSettings(["last_sync_at": ISO8601DateFormatter().string(from: Date(timeIntervalSinceNow: -3600))])
            let opened = phone.open(gap: 0)
            await opened.syncUnsentDictations().value
            #expect(!opened.isSyncing)
            #expect(phone.gist.uploads == 0)
        }
    }

    @Test("A sync that failed does not count as one, and its dictations go with the next")
    func failedSync() async throws {
        try await withPhone { phone in
            let offline = phone.open(online: { false })
            try await phone.dictate("a", with: offline)
            try await settle(offline)
            #expect(offline.lastSyncError != nil)
            #expect(phone.database.getSetting("last_sync_at") == nil)
            let online = phone.open()
            online.syncUnsentDictations()
            try await wait { try phone.synced == ["a"] }
        }
    }

    @Test("A shared sync that fails is tried again by itself")
    func triedAgain() async throws {
        try await withPhone { phone in
            let online = OSAllocatedUnfairLock(initialState: false)
            let app = phone.open(gap: 0.3, online: { online.withLock { $0 } })
            try await phone.dictate("a", with: app)
            try await settle(app)
            #expect(app.lastSyncError != nil)
            online.withLock { $0 = true }
            try await wait { try phone.synced == ["a"] }
        }
    }

    @Test("Several edits without a network do not put the next try off")
    func editsWhileOffline() async throws {
        try await withPhone { phone in
            let online = OSAllocatedUnfairLock(initialState: false)
            let app = phone.open(gap: 1, online: { online.withLock { $0 } })
            try await phone.dictate("a", with: app)
            for _ in 0..<5 {
                try await settle(app)
                app.triggerBackgroundSync()
            }
            try await settle(app)
            online.withLock { $0 = true }
            let start = ContinuousClock.now
            try await wait { try phone.synced == ["a"] }
            #expect(ContinuousClock.now - start < .seconds(10), "Counted one by one, the wait would be 32 seconds.")
        }
    }

    @Test("A clock that was set back hides no dictation")
    func clockSetBack() async throws {
        try await withPhone { phone in
            try phone.database.setSettings(["last_sync_at": ISO8601DateFormatter().string(from: Date(timeIntervalSinceNow: 86400))])
            let app = phone.open()
            try await phone.dictate("a", with: app)
            try await wait { try phone.synced == ["a"] }
        }
    }

    @Test("A dictation saved while a sync is sending is still seen as unsent")
    func savedDuringSync() async throws {
        try await withPhone { phone in
            let database = phone.database, gist = phone.gist
            try database.upsertHistory(HistoryItem(id: "a", source: .iPhoneKeyboard, state: .delivered, deliveredText: "One."))
            let slow = ScriptedTransport { request in
                if request.httpMethod == "PATCH" {
                    // The stored time has whole seconds.
                    try await Task.sleep(for: .seconds(1.2))
                    try database.upsertHistory(HistoryItem(id: "b", source: .iPhoneKeyboard, state: .delivered, deliveredText: "Two."))
                    try await Task.sleep(for: .seconds(1.2))
                }
                return try await gist.send(request)
            }
            _ = try await EncryptedGistSync(transport: slow).syncNow(
                database: database, config: CloudConfig(githubToken: "t", gistID: "g", gistAESKeyBase64: key))
            #expect(try phone.synced == ["a"])
            let opened = phone.open(gap: 0.1)
            opened.syncUnsentDictations()
            try await wait { try phone.synced == ["a", "b"] }
        }
    }

    @Test("Only a finished dictation counts as unsent")
    func onlyFinished() async throws {
        try await withPhone { phone in
            try phone.database.upsertHistory(HistoryItem(id: "failed", source: .iPhoneKeyboard, state: .failedRetryable))
            #expect(!phone.database.hasDictation(since: .distantPast))
            try phone.database.upsertHistory(HistoryItem(id: "a", source: .iPhoneKeyboard, state: .delivered, deliveredText: "One."))
            #expect(phone.database.hasDictation(since: Date(timeIntervalSinceNow: -60)))
            #expect(!phone.database.hasDictation(since: Date(timeIntervalSinceNow: 60)))
        }
    }
}
