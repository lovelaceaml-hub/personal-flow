import Foundation
import os
import Testing
@testable import PersonalFlowContracts

// Integrity rules for the live Deepgram stream. A stream that does not end with Deepgram's own
// Metadata (sent after CloseStream) is incomplete, and an incomplete stream must never be
// delivered as a finished transcript. The caller then transcribes the saved WAV instead.

/// A scripted socket. Results are delivered from `inbox`. Metadata is delivered only after
/// CloseStream is sent, and only when `sendsMetadata` is true. `sendData` blocks while `gateOpen` is false.
private final class ScriptedConnection: RealtimeWebSocketConnection, @unchecked Sendable {
    private let lock = NSLock()
    private var inbox: [String]
    private let sendsMetadata: Bool
    private var gateOpen: Bool
    private var closeSent = false
    private var metadataSent = false
    private var dataSent = 0

    init(inbox: [String], sendsMetadata: Bool, gateOpen: Bool = true) {
        self.inbox = inbox
        self.sendsMetadata = sendsMetadata
        self.gateOpen = gateOpen
    }

    /// Synchronous critical section. Async code calls this helper, never NSLock directly.
    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    func openGate() { locked { gateOpen = true } }

    var sentCount: Int { locked { dataSent } }

    func sendText(_ text: String) async throws {
        locked { if text.contains("CloseStream") { closeSent = true } }
    }

    func sendData(_ data: Data) async throws {
        while true {
            let open = locked { () -> Bool in
                if gateOpen { dataSent += 1 }
                return gateOpen
            }
            if open { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    func receiveText() async throws -> String {
        while true {
            let next: String? = locked {
                if !inbox.isEmpty { return inbox.removeFirst() }
                if sendsMetadata && closeSent && !metadataSent {
                    metadataSent = true
                    return #"{"type":"Metadata","request_id":"test-request"}"#
                }
                return nil
            }
            if let next { return next }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func close() {}
}

private struct ScriptedFactory: RealtimeWebSocketFactory {
    let conn: ScriptedConnection
    func connect(request: URLRequest) -> any RealtimeWebSocketConnection { conn }
}

private let finalResult = #"{"type":"Results","is_final":true,"channel":{"alternatives":[{"transcript":"hello world","confidence":0.9}]}}"#

@Suite("Deepgram stream integrity")
struct DeepgramIntegrityTests {
    @Test("A terminal error from the service stops capture intake immediately")
    func serviceErrorClosesIntake() async throws {
        let conn = ScriptedConnection(inbox: [#"{"type":"Error","message":"unavailable"}"#], sendsMetadata: false)
        let stream = DeepgramRealtimeStreamer(apiKey: "test", factory: ScriptedFactory(conn: conn))
        await stream.start()
        for _ in 0..<100 {
            stream.enqueuePCM16_16kHz(Data(count: 16))
            if stream.intake.counts.rejected > 0 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(stream.intake.counts.rejected > 0)
        await #expect(throws: CloudError.self) { try await stream.finish(timeoutSeconds: 1) }
    }


    @Test("a stream that never gets Metadata after CloseStream fails closed, even with final text")
    func missingMetadataIsIncomplete() async throws {
        let conn = ScriptedConnection(inbox: [finalResult], sendsMetadata: false)
        let streamer = DeepgramRealtimeStreamer(apiKey: "test-key", factory: ScriptedFactory(conn: conn))
        await streamer.start()
        streamer.enqueuePCM16_16kHz(Data(count: 3_200))

        do {
            _ = try await streamer.finish(timeoutSeconds: 0.5)
            Issue.record("finish() returned a transcript without the end-of-stream marker")
        } catch let error as CloudError {
            #expect(error.code == "stream_incomplete")
            #expect(error.retryable)
        }
    }

    @Test("a stream confirmed by Metadata after CloseStream returns its final text")
    func confirmedStreamReturnsText() async throws {
        let conn = ScriptedConnection(inbox: [finalResult], sendsMetadata: true)
        let streamer = DeepgramRealtimeStreamer(apiKey: "test-key", factory: ScriptedFactory(conn: conn))
        await streamer.start()
        streamer.enqueuePCM16_16kHz(Data(count: 3_200))

        let result = try await streamer.finish(timeoutSeconds: 2)
        #expect(result.text == "hello world")
    }

    @Test("interim corrections clear stale captions and final speech remains intact")
    func interimCorrectionCanClearPreview() async throws {
        let interim = #"{"type":"Results","is_final":false,"channel":{"alternatives":[{"transcript":"hello word"}]}}"#
        let empty = #"{"type":"Results","is_final":false,"channel":{"alternatives":[{"transcript":""}]}}"#
        let malformed = #"{"type":"Results","is_final":false,"channel":{"alternatives":[]}}"#
        let conn = ScriptedConnection(
            inbox: [interim, malformed, interim, empty, empty, finalResult, empty],
            sendsMetadata: true
        )
        let previews = OSAllocatedUnfairLock(initialState: [String]())
        let streamer = DeepgramRealtimeStreamer(
            apiKey: "test-key",
            factory: ScriptedFactory(conn: conn),
            onPartialTranscript: { preview in previews.withLock { $0.append(preview) } }
        )
        await streamer.start()

        let result = try await streamer.finish(timeoutSeconds: 2)
        #expect(previews.withLock { $0 } == ["hello word", "", "hello world"])
        #expect(result.text == "hello world")
    }

    @Test("audio enqueued while the socket stalls is all delivered, in order, with no silent drop")
    func stalledSocketDropsNothing() async throws {
        // Far more than the old 512-chunk bound. Under bufferingNewest the oldest chunks were discarded.
        let chunkCount = 1_200
        let conn = ScriptedConnection(inbox: [finalResult], sendsMetadata: true, gateOpen: false)
        let streamer = DeepgramRealtimeStreamer(apiKey: "test-key", factory: ScriptedFactory(conn: conn))
        await streamer.start()
        for _ in 0..<chunkCount {
            streamer.enqueuePCM16_16kHz(Data(count: 3_200))
        }
        conn.openGate()

        let result = try await streamer.finish(timeoutSeconds: 10)
        #expect(conn.sentCount == chunkCount, "sent \(conn.sentCount) of \(chunkCount) chunks")
        #expect(result.text == "hello world")
    }

    @Test("a connection that stands still keeps no more than its limit, and is never a finished transcript")
    func stalledSocketHasALimit() async throws {
        let conn = ScriptedConnection(inbox: [finalResult], sendsMetadata: true, gateOpen: false)
        let streamer = DeepgramRealtimeStreamer(apiKey: "test-key", unsentLimit: 1, factory: ScriptedFactory(conn: conn))
        await streamer.start()
        for _ in 0..<50 { streamer.enqueuePCM16_16kHz(Data(count: 3_200)) }
        #expect(streamer.intake.counts.accepted == 10 && streamer.intake.counts.rejected == 40)
        conn.openGate()
        do {
            _ = try await streamer.finish(timeoutSeconds: 2)
            Issue.record("finish() returned a transcript although sound was missing")
        } catch let error as CloudError {
            #expect(error.code == "network_unreachable" && error.retryable)
        }
    }

    @Test("sound that was sent makes room, however long the recording is")
    func sentSoundMakesRoom() async throws {
        let conn = ScriptedConnection(inbox: [finalResult], sendsMetadata: true)
        let streamer = DeepgramRealtimeStreamer(apiKey: "test-key", unsentLimit: 1, factory: ScriptedFactory(conn: conn))
        await streamer.start()
        for index in 1...60 {
            streamer.enqueuePCM16_16kHz(Data(count: 3_200))
            for _ in 0..<400 where conn.sentCount < index { try await Task.sleep(for: .milliseconds(5)) }
        }
        #expect(try await streamer.finish(timeoutSeconds: 4).text == "hello world")
        #expect(conn.sentCount == 60)
    }

    @Test("many sentences read the same live and at the end, whether distant voices are left out or not", arguments: [false, true])
    func manySentencesStayInOrder(nearVoiceOnly: Bool) async throws {
        func result(_ text: String, final: Bool) -> String {
            #"{"type":"Results","is_final":\#(final),"channel":{"alternatives":[{"transcript":"\#(text)"}]}}"#
        }
        let sentences = (1...300).map { "Sentence \($0)." }
        let inbox = sentences.flatMap { [result("Sen", final: false), result($0, final: true), result("", final: true)] }
        let previews = OSAllocatedUnfairLock(initialState: [String]())
        let streamer = DeepgramRealtimeStreamer(
            apiKey: "test-key", nearVoiceOnly: nearVoiceOnly, factory: ScriptedFactory(conn: ScriptedConnection(inbox: inbox, sendsMetadata: true)),
            onPartialTranscript: { text in previews.withLock { $0.append(text) } }
        )
        await streamer.start()
        let whole = sentences.joined(separator: " ")
        for _ in 0..<1_000 where previews.withLock({ $0.last }) != whole { try await Task.sleep(for: .milliseconds(5)) }
        #expect(previews.withLock { $0[2] } == "Sentence 1. Sen")
        #expect(previews.withLock { $0.last } == whole)
        #expect(try await streamer.finish(timeoutSeconds: 4).text == whole)
    }
}

/// Remembers the request the streamer opens, so a test can read its URL.
private final class RequestRecordingFactory: RealtimeWebSocketFactory, @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [URLRequest] = []
    let conn: ScriptedConnection
    init(conn: ScriptedConnection) { self.conn = conn }
    var first: URLRequest? { lock.lock(); defer { lock.unlock() }; return requests.first }
    func connect(request: URLRequest) -> any RealtimeWebSocketConnection {
        lock.lock(); requests.append(request); lock.unlock()
        return conn
    }
}

@Suite("Deepgram privacy")
struct DeepgramPrivacyTests {
    @Test("Every live stream opts out of Deepgram's Model Improvement Program")
    func streamURLCarriesMipOptOut() async throws {
        let factory = RequestRecordingFactory(conn: ScriptedConnection(inbox: [], sendsMetadata: false))
        let streamer = DeepgramRealtimeStreamer(apiKey: "test-key", vocabularyHint: "Wexcombridge", factory: factory)
        await streamer.start()
        let url = try #require(factory.first?.url)
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(url.host == "api.deepgram.com")
        #expect(items.filter { $0.name == "mip_opt_out" }.map(\.value) == ["true"])
        streamer.cancel()
    }
}
