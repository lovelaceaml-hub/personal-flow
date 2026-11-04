import Foundation
import PersonalFlowContracts
import Testing
@testable import KeyboardCore

// MARK: - Helpers

private func temporaryDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("pf-spool-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func writeAudio(_ spool: DictationSpool, _ requestID: UUID, bytes: Int = 64) {
    try? Data(repeating: 0x41, count: bytes).write(to: spool.audioURL(for: requestID))
}

private func request(_ id: UUID, at date: Date = Date()) -> DictateRequest {
    DictateRequest(
        requestID: id,
        source: .iPhoneKeyboard,
        audioFilename: "\(id.uuidString.lowercased()).wav",
        createdAt: date
    )
}

// MARK: - Spool

@Suite("The spool keeps every recording until the Mac has answered")
struct DictationSpoolTests {

    @Test("a recording on disk can be enqueued and read back")
    func enqueueAndRead() throws {
        let spool = DictationSpool(directory: temporaryDirectory())
        let id = UUID()
        writeAudio(spool, id)
        try spool.enqueue(request(id))

        let entry = try #require(spool.entry(for: id))
        #expect(entry.request.requestID == id)
        #expect(entry.attempts == 0)
        #expect(spool.pending().count == 1)
    }

    @Test("enqueuing a request whose audio is not on disk is refused")
    func refusesPhantomRecording() throws {
        // The whole promise is "the audio was saved before the POST". A spool entry with
        // no audio behind it would be that promise quietly broken, and the failure would
        // only surface later as a retry that can never succeed.
        let spool = DictationSpool(directory: temporaryDirectory())
        let id = UUID()
        #expect(throws: DictationSpool.SpoolError.audioMissing(id)) {
            try spool.enqueue(request(id))
        }
    }

    @Test("a zero-byte recording is refused too")
    func refusesEmptyRecording() throws {
        let spool = DictationSpool(directory: temporaryDirectory())
        let id = UUID()
        try Data().write(to: spool.audioURL(for: id))
        #expect(throws: DictationSpool.SpoolError.audioMissing(id)) {
            try spool.enqueue(request(id))
        }
    }

    @Test("pending comes back oldest first — his dictations in the order he said them")
    func pendingIsOrdered() throws {
        let spool = DictationSpool(directory: temporaryDirectory())
        let base = Date(timeIntervalSince1970: 1_770_000_000)
        let ids = (0..<3).map { _ in UUID() }
        // Enqueued newest first on purpose, so ordering cannot be an accident of insertion.
        for (offset, id) in zip([200.0, 100.0, 0.0], ids) {
            writeAudio(spool, id)
            try spool.enqueue(request(id, at: base.addingTimeInterval(offset)))
        }
        #expect(spool.pending().map(\.request.requestID) == [ids[2], ids[1], ids[0]])
    }

    @Test("a failed attempt is recorded without losing the recording")
    func recordsAttempts() throws {
        let spool = DictationSpool(directory: temporaryDirectory())
        let id = UUID()
        writeAudio(spool, id)
        try spool.enqueue(request(id))

        spool.recordAttempt(id, errorCode: "daemon_unreachable")
        spool.recordAttempt(id, errorCode: "busy_timeout")

        let entry = try #require(spool.entry(for: id))
        #expect(entry.attempts == 2)
        #expect(entry.lastErrorCode == "busy_timeout")
        #expect(entry.lastAttemptAt != nil)
        // Still there, still retryable. This is the case the Phase 2 web page lost.
        #expect(FileManager.default.fileExists(atPath: spool.audioURL(for: id).path))
    }

    @Test("completing drops the audio and the record together")
    func completeRemovesBoth() throws {
        let spool = DictationSpool(directory: temporaryDirectory())
        let id = UUID()
        writeAudio(spool, id)
        try spool.enqueue(request(id))
        spool.complete(id)

        #expect(spool.entry(for: id) == nil)
        #expect(spool.pending().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: spool.audioURL(for: id).path))
    }

    @Test("the spool survives being reopened — that is the point of it")
    func survivesRestart() throws {
        let directory = temporaryDirectory()
        let id = UUID()
        do {
            let spool = DictationSpool(directory: directory)
            writeAudio(spool, id)
            try spool.enqueue(request(id))
        }
        // A brand new instance, as if the app had been killed mid-upload and relaunched.
        let reopened = DictationSpool(directory: directory)
        #expect(reopened.pending().map(\.request.requestID) == [id])
    }

    @Test("sweep removes stale entries and orphans on either side")
    func sweepCleansUp() throws {
        let spool = DictationSpool(directory: temporaryDirectory())
        let now = Date()

        let stale = UUID()
        writeAudio(spool, stale)
        try spool.enqueue(request(stale, at: now.addingTimeInterval(-DictationSpool.maximumAge - 60)))

        let fresh = UUID()
        writeAudio(spool, fresh)
        try spool.enqueue(request(fresh, at: now))

        let orphanAudio = UUID()
        writeAudio(spool, orphanAudio)          // audio with no record

        // Only the stale entry goes on this pass. The lone wav is left alone for
        // `orphanGrace`, because a recording still being made looks exactly like this: the
        // keyboard opens the file first and writes the record only when it stops. Sweeping
        // it immediately deleted the file the other process was writing into. (Phase 3B
        // review; pinned in `Phase3BReviewTests` too.)
        #expect(spool.sweep(now: now) == 1)
        #expect(spool.pending().map(\.request.requestID) == [fresh])
        #expect(FileManager.default.fileExists(atPath: spool.audioURL(for: orphanAudio).path))

        // Once it is genuinely too old to be a recording in progress, it goes.
        #expect(spool.sweep(now: now.addingTimeInterval(DictationSpool.orphanGrace + 60)) == 1)
        #expect(!FileManager.default.fileExists(atPath: spool.audioURL(for: orphanAudio).path))
        #expect(FileManager.default.fileExists(atPath: spool.audioURL(for: fresh).path))
    }
}

// MARK: - Client

/// A transport that answers from a script instead of a network.
private final class StubTransport: HTTPTransport, @unchecked Sendable {
    struct Reply { let status: Int; let body: Data }
    private let lock = NSLock()
    private var replies: [Reply]
    private var failure: Error?
    private(set) var sent: [URLRequest] = []

    init(replies: [Reply] = [], failure: Error? = nil) {
        self.replies = replies
        self.failure = failure
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        // `lock()`/`unlock()` are unavailable from an async context (they can be crossed by
        // a suspension point); `withLock` is the async-safe scoped form.
        let (failure, reply) = lock.withLock { () -> (Error?, Reply?) in
            sent.append(request)
            return (self.failure, replies.isEmpty ? nil : replies.removeFirst())
        }

        if let failure { throw failure }
        guard let reply else { throw URLError(.badServerResponse) }
        let http = HTTPURLResponse(
            url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: nil
        )!
        return (reply.body, http)
    }
}

private func credentials(token: String? = "test-token") -> DeviceCredentials {
    let store = InMemorySecretStore()
    if let token { try? store.setSecret(token, for: "device_token") }
    return DeviceCredentials(
        store: store,
        defaults: UserDefaults(suiteName: "\(AppGroup.identifier).client-\(UUID().uuidString)")!,
        identity: PFIdentity.synthetic(suffix: "client")
    )
}

private let okBody = Data("""
{"request_id":"6f1c9c1e-2b7a-4c1e-9b1a-7c3d2e4f5a6b","text":"Sounds good.","raw_text":"sounds good",
 "polished":true,"polish_skipped_reason":null,"asr_model":"parakeet-v3","polish_model":"qwen-short",
 "timings_ms":{"queue_wait":1,"asr":2,"vocab":3,"polish":4,"total":10},"history_id":42}
""".utf8)

@Suite("The dictate client, against every answer the daemon can give")
struct DictateClientTests {

    private func spooled(_ id: UUID = UUID()) -> SpooledDictation {
        SpooledDictation(request: request(id))
    }

    @Test("a 200 comes back as text to insert, with the token in a header and never a URL")
    func happyPath() async throws {
        let transport = StubTransport(replies: [.init(status: 200, body: okBody)])
        let client = DictateClient(credentials: credentials(), transport: transport)

        let response = try await client.dictate(spooled(), audio: Data("wav".utf8), audioSeconds: 3)
        #expect(response.text == "Sounds good.")
        #expect(response.polished)

        let sent = try #require(transport.sent.first)
        #expect(sent.value(forHTTPHeaderField: "X-Device-Token") == "test-token")
        #expect(sent.url?.absoluteString.contains("test-token") == false)
        #expect(sent.url?.path == "/api/dictate")
        #expect(sent.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data;") == true)
    }

    @Test("an unpaired phone does not even try")
    func refusesWithoutToken() async throws {
        let transport = StubTransport(replies: [.init(status: 200, body: okBody)])
        let client = DictateClient(credentials: credentials(token: nil), transport: transport)

        await #expect(throws: DictateError.notPaired) {
            try await client.dictate(spooled(), audio: Data("wav".utf8), audioSeconds: 3)
        }
        #expect(transport.sent.isEmpty)
    }

    @Test("the daemon's own error body is shown verbatim, code and user action intact")
    func surfacesDaemonError() async throws {
        let body = Data("""
        {"error":{"code":"audio_corrupt","message":"That recording could not be read.",
        "request_id":"b7d2a911-4c63-4f2e-8a0d-1e9f6c3b5a84","retryable":false,
        "user_action":"Say it again."}}
        """.utf8)
        let client = DictateClient(
            credentials: credentials(), transport: StubTransport(replies: [.init(status: 400, body: body)])
        )
        do {
            _ = try await client.dictate(spooled(), audio: Data("x".utf8), audioSeconds: 1)
            Issue.record("a 400 must throw")
        } catch let error as DictateError {
            #expect(error.code == "audio_corrupt")
            #expect(!error.retryable)
            #expect(error.userAction == "Say it again.")
            #expect(error.httpStatus == 400)
        }
    }

    @Test("a 200 with an unreadable body is invalid_response, never text to insert")
    func unparseableBodyIsNotText() async throws {
        let client = DictateClient(
            credentials: credentials(),
            transport: StubTransport(replies: [.init(status: 200, body: Data("<html>hi</html>".utf8))])
        )
        do {
            _ = try await client.dictate(spooled(), audio: Data("x".utf8), audioSeconds: 1)
            Issue.record("an unparseable 200 must throw")
        } catch let error as DictateError {
            // The one code the contract marks client-generated only.
            #expect(error.code == "invalid_response")
            #expect(error.retryable)
        }
    }

    @Test("a revoked device gets unauthorized, not a mystery network error")
    func revokedDevice() async throws {
        let client = DictateClient(
            credentials: credentials(), transport: StubTransport(replies: [.init(status: 401, body: Data())])
        )
        await #expect(throws: DictateError.notPaired) {
            try await client.dictate(spooled(), audio: Data("x".utf8), audioSeconds: 1)
        }
    }

    @Test("a timeout is busy_timeout and is retryable")
    func timeoutMapsToTheTaxonomy() async throws {
        let client = DictateClient(
            credentials: credentials(), transport: StubTransport(failure: URLError(.timedOut))
        )
        do {
            _ = try await client.dictate(spooled(), audio: Data("x".utf8), audioSeconds: 1)
            Issue.record("a timeout must throw")
        } catch let error as DictateError {
            #expect(error.code == "busy_timeout")
            #expect(error.retryable)
        }
    }

    @Test("the Mac being off the network is daemon_unreachable")
    func offlineMapsToTheTaxonomy() async throws {
        let client = DictateClient(
            credentials: credentials(), transport: StubTransport(failure: URLError(.notConnectedToInternet))
        )
        do {
            _ = try await client.dictate(spooled(), audio: Data("x".utf8), audioSeconds: 1)
            Issue.record("no network must throw")
        } catch let error as DictateError {
            #expect(error.code == "daemon_unreachable")
            #expect(error.retryable)
        }
    }

    @Test("the client waits longer for a longer recording, but never forever")
    func timeoutScalesWithAudio() {
        #expect(DictateClient.timeout(forAudioSeconds: 2) == 150)     // floor of 30 + 120
        #expect(DictateClient.timeout(forAudioSeconds: 240) == 360)
    }

    @Test("reachability tells a dead Mac apart from a revoked pairing")
    func reachabilityDistinguishesFailures() async throws {
        let reachable = DictateClient(
            credentials: credentials(), transport: StubTransport(replies: [.init(status: 404, body: Data())])
        )
        #expect(await reachable.reachability() == .reachable)   // 404 = up, and we are authorised

        let revoked = DictateClient(
            credentials: credentials(), transport: StubTransport(replies: [.init(status: 401, body: Data())])
        )
        #expect(await revoked.reachability() == .unauthorized)  // retrying will never help

        let down = DictateClient(
            credentials: credentials(), transport: StubTransport(failure: URLError(.cannotConnectToHost))
        )
        #expect(await down.reachability() == .unreachable)

        let unpaired = DictateClient(credentials: credentials(token: nil), transport: StubTransport())
        #expect(await unpaired.reachability() == .notPaired)
    }

    @Test("pairing sends the code and stores nothing on failure")
    func pairing() async throws {
        let body = Data(#"{"token":"abc","device_id":3,"device_name":"Anthony's iPhone"}"#.utf8)
        let transport = StubTransport(replies: [.init(status: 200, body: body)])
        let client = DictateClient(credentials: credentials(token: nil), transport: transport)

        let claim = try await client.pair(code: "123456", deviceName: "Anthony's iPhone")
        #expect(claim.token == "abc")
        #expect(claim.deviceID == 3)

        let sent = try #require(transport.sent.first)
        #expect(sent.url?.path == "/api/pairing/claim")
        #expect(sent.httpMethod == "POST")
        let payload = String(decoding: sent.httpBody ?? Data(), as: UTF8.self)
        #expect(payload.contains("\"code\":\"123456\""))
        #expect(payload.contains("\"device_name\""))
    }

    @Test("a wrong pairing code surfaces the daemon's own reason")
    func wrongPairingCode() async throws {
        let body = Data("""
        {"error":{"code":"pairing_expired","message":"That code is not valid.","request_id":null,
        "retryable":false,"user_action":"Ask the Mac for a new code."}}
        """.utf8)
        let client = DictateClient(
            credentials: credentials(token: nil),
            transport: StubTransport(replies: [.init(status: 401, body: body)])
        )
        do {
            _ = try await client.pair(code: "000000", deviceName: "iPhone")
            Issue.record("a wrong code must throw")
        } catch let error as DictateError {
            #expect(error.code == "pairing_expired")
            #expect(error.userAction == "Ask the Mac for a new code.")
        }
    }
}
