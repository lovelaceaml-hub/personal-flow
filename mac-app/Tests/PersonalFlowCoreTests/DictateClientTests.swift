import Foundation
import Testing
@testable import PersonalFlowCore

/// No daemon is started or contacted here. Track A's daemon may not exist yet, and
/// `daemon_unreachable` has to be an honest first-class state either way — so every path is
/// driven through a stub transport.
private struct StubTransport: DictateTransport {
    let handler: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await handler(request)
    }
}

private func http(_ status: Int) -> HTTPURLResponse {
    HTTPURLResponse(url: URL(string: "http://127.0.0.1:8827/api/dictate")!,
                    statusCode: status, httpVersion: nil, headerFields: nil)!
}

private let testBaseURL = URL(string: "http://127.0.0.1:8827")!
private let requestID = UUID(uuidString: "6f1c9c1e-2b7a-4c1e-9b1a-7c3d2e4f5a6b")!

private func makeRequest() -> DictateRequest {
    DictateRequest(requestID: requestID, audioURL: URL(fileURLWithPath: "/tmp/\(requestID).wav"))
}

private func makeClient(
    _ handler: @escaping @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
) -> DictateClient {
    DictateClient(
        config: DictateClientConfig(baseURL: testBaseURL),
        transport: StubTransport(handler: handler)
    )
}

@Suite("Multipart body")
struct MultipartBodyTests {

    private func text(of body: Data) -> String {
        String(decoding: body, as: UTF8.self)
    }

    @Test("the body carries exactly the contract's fields")
    func requiredFields() {
        let body = MultipartBody.encode(makeRequest(), audio: Data("RIFFfake".utf8), boundary: "B")
        let rendered = text(of: body)

        #expect(rendered.contains("name=\"audio\"; filename=\"\(requestID.uuidString).wav\""))
        #expect(rendered.contains("Content-Type: audio/wav"))
        #expect(rendered.contains("RIFFfake"))
        #expect(rendered.contains("name=\"request_id\"\r\n\r\n\(requestID.uuidString)\r\n"))
        #expect(rendered.contains("name=\"source\"\r\n\r\nmac\r\n"))
        #expect(rendered.hasPrefix("--B\r\n"))
        #expect(rendered.hasSuffix("--B--\r\n"))
    }

    @Test("optional fields are omitted, never sent empty")
    func optionalFieldsOmitted() {
        let bare = text(of: MultipartBody.encode(makeRequest(), audio: Data(), boundary: "B"))
        #expect(bare.contains("polish") == false)

        var withOptions = makeRequest()
        withOptions.polish = "off"
        withOptions.polishDeadlineMS = 1500
        let full = text(of: MultipartBody.encode(withOptions, audio: Data(), boundary: "B"))
        #expect(full.contains("name=\"polish\"\r\n\r\noff\r\n"))
        #expect(full.contains("name=\"polish_deadline_ms\"\r\n\r\n1500\r\n"))
    }

    @Test("audio bytes survive byte-for-byte, including bytes that look like a boundary")
    func binarySafety() throws {
        let audio = Data([0x00, 0x0D, 0x0A, 0xFF, 0x2D, 0x2D, 0x42])
        let body = MultipartBody.encode(makeRequest(), audio: audio, boundary: "B")
        // Find the audio between its header and the CRLF that closes the part.
        let marker = Data("audio/wav\r\n\r\n".utf8)
        let start = try #require(body.range(of: marker)).upperBound
        #expect(body[start..<(start + audio.count)] == audio)
    }

    @Test("each request gets a fresh boundary")
    func freshBoundary() {
        #expect(MultipartBody.boundary() != MultipartBody.boundary())
        #expect(MultipartBody.contentType(boundary: "B") == "multipart/form-data; boundary=B")
    }
}

@Suite("Dictate client outcomes")
struct DictateClientTests {

    @Test("a 200 with the golden body succeeds")
    func success() async throws {
        let fixture = try Repo.fixture("dictate_response_ok.json")
        let client = makeClient { _ in (fixture, http(200)) }

        let outcome = await client.dictate(makeRequest(), audio: Data())
        guard case .success(let response) = outcome else {
            Issue.record("expected success, got \(outcome)")
            return
        }
        #expect(response.text == "Sounds good, see you at seven.")
    }

    @Test("the request is a POST to 127.0.0.1:8827/api/dictate with a multipart content type")
    func requestShape() async throws {
        let seen = Captured()
        let client = makeClient { request in
            await seen.set(request)
            return (try Repo.fixture("dictate_response_ok.json"), http(200))
        }
        _ = await client.dictate(makeRequest(), audio: Data("RIFF".utf8))

        let request = await seen.value
        #expect(request?.url?.absoluteString == "http://127.0.0.1:8827/api/dictate")
        #expect(request?.httpMethod == "POST")
        #expect(request?.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true)
        #expect(request?.httpBody?.isEmpty == false)
    }

    @Test("a refused connection is daemon_unreachable, not a mystery")
    func daemonUnreachable() async {
        let client = makeClient { _ in throw URLError(.cannotConnectToHost) }
        guard case .failure(let error) = await client.dictate(makeRequest(), audio: Data()) else {
            Issue.record("expected a failure")
            return
        }
        #expect(error.code == .daemonUnreachable)
        #expect(error.retryable)
        #expect(error.requestID == requestID)
    }

    @Test("a transport that never answers hits the hard timeout")
    func hardTimeout() async {
        let client = DictateClient(
            config: DictateClientConfig(baseURL: testBaseURL, hardTimeout: 0.05),
            transport: StubTransport { _ in
                try await Task.sleep(nanoseconds: 30_000_000_000)
                return (Data(), http(200))
            }
        )
        guard case .failure(let error) = await client.dictate(makeRequest(), audio: Data()) else {
            Issue.record("expected a timeout failure")
            return
        }
        #expect(error.code == .busyTimeout)
        #expect(error.retryable)
    }

    @Test("a contract error body is surfaced with its own code and next action")
    func errorBody() async throws {
        let fixture = try Repo.fixture("dictate_response_error.json")
        let client = makeClient { _ in (fixture, http(500)) }

        guard case .failure(let error) = await client.dictate(makeRequest(), audio: Data()) else {
            Issue.record("expected a failure")
            return
        }
        #expect(error.code == .asrFailure)
        #expect(error.userAction == "Use Retry from the menu — the audio was kept.")
    }

    @Test("a 409 request_conflict keeps its code")
    func conflict() async {
        let body = Data("""
        {"error":{"code":"request_conflict","message":"Different audio for the same id.",
        "request_id":"6f1c9c1e-2b7a-4c1e-9b1a-7c3d2e4f5a6b","retryable":false,
        "user_action":"Dictate again."}}
        """.utf8)
        let client = makeClient { _ in (body, http(409)) }

        guard case .failure(let error) = await client.dictate(makeRequest(), audio: Data()) else {
            Issue.record("expected a failure")
            return
        }
        #expect(error.code == .requestConflict)
        #expect(error.retryable == false)
    }

    @Test("a 200 with a malformed body is a failure, never a paste")
    func malformedSuccessBody() async {
        let client = makeClient { _ in (Data("{\"almost\":true}".utf8), http(200)) }
        guard case .failure(let error) = await client.dictate(makeRequest(), audio: Data()) else {
            Issue.record("expected a failure")
            return
        }
        #expect(error.code == .invalidResponse)
    }

    @Test("a non-200 with an unreadable body is still a failure")
    func malformedErrorBody() async {
        let client = makeClient { _ in (Data("<html>502</html>".utf8), http(502)) }
        guard case .failure(let error) = await client.dictate(makeRequest(), audio: Data()) else {
            Issue.record("expected a failure")
            return
        }
        #expect(error.code == .invalidResponse)
    }

    @Test("a 200 echoing a different request id is rejected, not pasted")
    func mismatchedEcho() async throws {
        // The golden OK fixture, but sent in answer to a DIFFERENT request.
        let fixture = try Repo.fixture("dictate_response_ok.json")
        let client = makeClient { _ in (fixture, http(200)) }
        let other = DictateRequest(requestID: UUID(), audioURL: URL(fileURLWithPath: "/tmp/x.wav"))

        guard case .failure(let error) = await client.dictate(other, audio: Data()) else {
            Issue.record("expected a stale-request failure")
            return
        }
        #expect(error.code == .staleRequest)
    }

    @Test("a 401 keeps the unauthorized code (the phone/tailnet path)")
    func unauthorized() async {
        let body = Data("""
        {"error":{"code":"unauthorized","message":"Device token missing.","request_id":null,
        "retryable":false,"user_action":"Pair this device again."}}
        """.utf8)
        let client = makeClient { _ in (body, http(401)) }
        guard case .failure(let error) = await client.dictate(makeRequest(), audio: Data()) else {
            Issue.record("expected a failure")
            return
        }
        #expect(error.code == .unauthorized)
        // The body had a null id; the client fills in the one it actually sent.
        #expect(error.requestID == requestID)
    }
}

/// Tiny actor so the stub can hand the request back across the concurrency boundary.
private actor Captured {
    private(set) var value: URLRequest?
    func set(_ request: URLRequest) { value = request }
}
