import Foundation
import PersonalFlowContracts
import Testing
@testable import AppCore

/// The console tabs are a client of routes the daemon already served in Phase 2, so the
/// thing that can actually break here is decoding: SQLite hands FastAPI integers where a
/// Swift `Bool` is expected, and a decoder that is strict about that fails the whole list.
private struct StubTransport: HTTPTransport {
    let status: Int
    let body: Data
    /// Captures what was sent, so "the token is a header and never a URL" is a test rather
    /// than a comment.
    final class Sent: @unchecked Sendable {
        var requests: [URLRequest] = []
    }
    let sent = Sent()

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        sent.requests.append(request)
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil
        )!
        return (body, response)
    }
}

private func pairedCredentials() -> DeviceCredentials {
    let store = InMemorySecretStore(["device_token": "test-token-value"])
    return DeviceCredentials(
        store: store,
        defaults: UserDefaults(suiteName: "\(AppGroup.identifier).console-tests")!,
        identity: PFIdentity.synthetic(suffix: "console")
    )
}

@Suite("The console client reads what the Mac already knows")
struct ConsoleClientTests {

    @Test("history decodes the daemon's real row shape, including 0/1 for polished")
    func historyDecodes() async throws {
        let body = Data("""
        {"items": [
          {"id": 7, "request_id": "abc", "source": "iphone_keyboard", "state": "delivered",
           "delivered_text": "Sounds good. See you at seven.", "delivered_polished": 1,
           "error_code": null, "created_at": 1786000000.0, "audio_sha256": "x",
           "profile_id": "general", "updated_at": 1786000001.0},
          {"id": 6, "request_id": "def", "source": "mac", "state": "failed",
           "delivered_text": null, "delivered_polished": 0,
           "error_code": "asr_failure", "created_at": 1785990000.0, "audio_sha256": "y",
           "profile_id": "general", "updated_at": 1785990001.0}
        ]}
        """.utf8)
        let transport = StubTransport(status: 200, body: body)
        let items = try await ConsoleClient(credentials: pairedCredentials(), transport: transport).history()

        #expect(items.count == 2)
        #expect(items[0].displayText == "Sounds good. See you at seven.")
        #expect(items[0].deliveredPolished)
        #expect(items[0].failed == false)
        // A failed dictation has no text at all. Showing a blank row would read as an empty
        // dictation rather than one that went wrong.
        #expect(items[1].failed)
        #expect(items[1].errorCode == "asr_failure")
        #expect(items[1].deliveredPolished == false)
    }

    @Test("the token travels as a header and never in the URL")
    func tokenIsAHeader() async throws {
        let transport = StubTransport(status: 200, body: Data(#"{"items": []}"#.utf8))
        _ = try await ConsoleClient(credentials: pairedCredentials(), transport: transport).vocabulary()

        let request = try #require(transport.sent.requests.first)
        #expect(request.value(forHTTPHeaderField: "X-Device-Token") == "test-token-value")
        #expect(request.url?.absoluteString.contains("test-token-value") == false)
        #expect(request.url?.path == "/api/vocabulary")
    }

    @Test("an unpaired phone never sends a request at all")
    func unpairedRefuses() async {
        let credentials = DeviceCredentials(
            store: InMemorySecretStore(),
            defaults: UserDefaults(suiteName: "\(AppGroup.identifier).console-tests-2")!,
            identity: PFIdentity.synthetic(suffix: "console-unpaired")
        )
        let transport = StubTransport(status: 200, body: Data(#"{"items": []}"#.utf8))
        await #expect(throws: DictateError.self) {
            _ = try await ConsoleClient(credentials: credentials, transport: transport).snippets()
        }
        #expect(transport.sent.requests.isEmpty)
    }

    @Test("a revoked pairing is unauthorized, not an empty list")
    func revokedPairing() async {
        let body = Data(#"{"error":{"code":"unauthorized","message":"Pair this iPhone again.","request_id":null,"retryable":false,"user_action":null}}"#.utf8)
        let transport = StubTransport(status: 401, body: body)
        let client = ConsoleClient(credentials: pairedCredentials(), transport: transport)
        await #expect(throws: DictateError.self) { _ = try await client.history() }
    }

    @Test("a snippet the daemon refuses surfaces the daemon's own reason")
    func refusedSnippet() async throws {
        // The daemon refuses a trigger containing "new line" because the newline pass eats
        // the phrase before any snippet is looked up. The app must show that sentence, not
        // a generic failure — it is the only thing that explains what to type instead.
        let body = Data(#"{"error":{"code":"invalid_request","message":"Don't use \"new line\" in a trigger.","request_id":null,"retryable":false,"user_action":null}}"#.utf8)
        let transport = StubTransport(status: 400, body: body)
        let client = ConsoleClient(credentials: pairedCredentials(), transport: transport)
        do {
            try await client.addSnippet(trigger: "new line please", expansion: "x")
            Issue.record("a refused snippet must throw")
        } catch let error as DictateError {
            #expect(error.code == "invalid_request")
            #expect(error.message.contains("new line"))
        }
    }
}
