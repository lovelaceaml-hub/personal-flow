import Foundation
import Testing
@testable import PersonalFlowCore

/// `POST /api/command` over a stub transport. No daemon is contacted.

private struct StubTransport: DictateTransport {
    let handler: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await handler(request)
    }
}

private func http(_ status: Int) -> HTTPURLResponse {
    HTTPURLResponse(url: URL(string: "http://127.0.0.1:8827/api/command")!,
                    statusCode: status, httpVersion: nil, headerFields: nil)!
}

private let testBaseURL = URL(string: "http://127.0.0.1:8827")!
private let requestID = UUID(uuidString: "6f1c9c1e-2b7a-4c1e-9b1a-7c3d2e4f5a6b")!
private let selection = "we need to reschedule the meeting on friday"

private func makeRequest(selectionText: String = selection) -> CommandRequest {
    CommandRequest(
        requestID: requestID,
        audioURL: URL(fileURLWithPath: "/tmp/\(requestID).wav"),
        selectionText: selectionText
    )
}

private func okBody(
    requestID: UUID = requestID, unchanged: Bool = false, historyID: String = "7"
) -> Data {
    Data("""
    {"request_id":"\(requestID.uuidString)",
     "rewritten_text":"We need to reschedule Friday's meeting.",
     "instruction_text":"make this shorter",
     "unchanged":\(unchanged),
     "model":"qwen-long",
     "command":{"slug":"adhoc","name":"Spoken instruction"},
     "timings_ms":{"queue_wait":1,"asr":300,"vocab":1,"command":700,"total":1010},
     "history_id":\(historyID)}
    """.utf8)
}

private func client(_ handler: @escaping @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)) -> CommandClient {
    CommandClient(
        config: DictateClientConfig(baseURL: testBaseURL, hardTimeout: 2),
        transport: StubTransport(handler: handler)
    )
}

@Suite("The command request body")
struct CommandMultipartTests {

    private func rendered(_ selectionText: String = selection) -> String {
        let body = MultipartBody.encode(
            makeRequest(selectionText: selectionText), audio: Data("RIFFfake".utf8), boundary: "B"
        )
        return String(decoding: body, as: UTF8.self)
    }

    @Test("the body carries the audio, the id, the source and the selection")
    func requiredFields() {
        let body = rendered()
        #expect(body.contains("name=\"instruction_audio\"; filename=\"\(requestID.uuidString).wav\""))
        #expect(body.contains("Content-Type: audio/wav"))
        #expect(body.contains("name=\"request_id\"\r\n\r\n\(requestID.uuidString)"))
        #expect(body.contains("name=\"source\"\r\n\r\nmac"))
        #expect(body.contains("name=\"selection_text\"\r\n\r\n\(selection)"))
        #expect(body.hasSuffix("--B--\r\n"))
    }

    @Test("the selection travels verbatim — line breaks, indentation and all")
    func selectionIsNotTidied() {
        // Whatever comes back replaces this text character for character. A helpful trim
        // here would rewrite something different from what is on his screen.
        let awkward = "  line one\n\n\tline two with a tab  "
        #expect(rendered(awkward).contains("name=\"selection_text\"\r\n\r\n\(awkward)\r\n"))
    }

    @Test("a selection with non-ASCII text survives as UTF-8")
    func unicodeSurvives() {
        let text = "Passover — Ahnsahnghong’s teaching · 어머니"
        #expect(rendered(text).contains(text))
    }

    @Test("the route is /api/command, not /api/dictate")
    func endpoint() {
        #expect(DictateClientConfig(baseURL: testBaseURL).commandURL.path == "/api/command")
    }

    @Test("a command waits much longer than a dictation, because it has no fallback text")
    func timeoutProfile() {
        let command = DictateClientConfig.command(baseURL: testBaseURL)
        #expect(command.hardTimeout == 90)
        #expect(command.hardTimeout > DictateClientConfig(baseURL: testBaseURL).hardTimeout)
    }
}

@Suite("Reading the answer")
struct CommandResponseTests {

    @Test("a 200 decodes into every field the Mac acts on")
    func decodesOK() async {
        let outcome = await client { _ in (okBody(), http(200)) }
            .run(makeRequest(), audio: Data("RIFF".utf8))
        guard case .success(let response) = outcome else {
            Issue.record("expected success, got \(outcome)"); return
        }
        #expect(response.rewrittenText == "We need to reschedule Friday's meeting.")
        #expect(response.instructionText == "make this shorter")
        #expect(response.unchanged == false)
        #expect(response.command == CommandIdentity(slug: "adhoc", name: "Spoken instruction"))
        #expect(response.timingsMS.command == 700)
        #expect(response.historyID == 7)
    }

    @Test("history off means a null history id, not a decode failure")
    func nullHistoryID() async {
        let outcome = await client { _ in (okBody(historyID: "null"), http(200)) }
            .run(makeRequest(), audio: Data("RIFF".utf8))
        guard case .success(let response) = outcome else {
            Issue.record("expected success, got \(outcome)"); return
        }
        #expect(response.historyID == nil)
    }

    @Test("a rewrite carrying someone else's id is rejected at the wire, before any state")
    func staleIDRejected() async {
        let other = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        let outcome = await client { _ in (okBody(requestID: other), http(200)) }
            .run(makeRequest(), audio: Data("RIFF".utf8))
        guard case .failure(let error) = outcome else {
            Issue.record("a mismatched id must never be a success"); return
        }
        #expect(error.code == .staleRequest)
    }

    @Test("a 200 with an unreadable body is a failure, never a paste")
    func malformedBody() async {
        let outcome = await client { _ in (Data("{not json".utf8), http(200)) }
            .run(makeRequest(), audio: Data("RIFF".utf8))
        guard case .failure(let error) = outcome else {
            Issue.record("expected a failure"); return
        }
        #expect(error.code == .invalidResponse)
    }

    @Test("the daemon's refusal is shown verbatim, code and next step intact")
    func rejectedByGuards() async {
        let body = Data("""
        {"error":{"code":"command_rejected",
         "message":"That rewrite didn't look right, so your text was left alone.",
         "request_id":"\(requestID.uuidString)","retryable":true,
         "user_action":"Nothing changed. Try again, or word the instruction differently."}}
        """.utf8)
        let outcome = await client { _ in (body, http(409)) }
            .run(makeRequest(), audio: Data("RIFF".utf8))
        guard case .failure(let error) = outcome else {
            Issue.record("expected a failure"); return
        }
        #expect(error.code == .commandRejected)
        #expect(error.message.contains("left alone"))
        #expect(error.userAction.contains("Nothing changed"))
    }

    @Test("nothing selected comes back as its own code, not a generic one")
    func noSelectionCode() async {
        let body = Data("""
        {"error":{"code":"no_selection","message":"Nothing was selected.",
         "request_id":null,"retryable":false,"user_action":"Select some text first."}}
        """.utf8)
        let outcome = await client { _ in (body, http(400)) }
            .run(makeRequest(), audio: Data("RIFF".utf8))
        guard case .failure(let error) = outcome else {
            Issue.record("expected a failure"); return
        }
        #expect(error.code == .noSelection)
    }

    @Test("a non-200 with an unreadable body is still a failure")
    func malformedError() async {
        let outcome = await client { _ in (Data("<html>502</html>".utf8), http(502)) }
            .run(makeRequest(), audio: Data("RIFF".utf8))
        guard case .failure(let error) = outcome else {
            Issue.record("expected a failure"); return
        }
        #expect(error.code == .invalidResponse)
    }

    @Test("a daemon that never answers times out rather than hanging the pill forever")
    func hardTimeout() async {
        let outcome = await client { _ in
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return (okBody(), http(200))
        }.run(makeRequest(), audio: Data("RIFF".utf8))
        guard case .failure(let error) = outcome else {
            Issue.record("expected a timeout"); return
        }
        #expect(error.code == .busyTimeout)
    }

    @Test("a refused connection is daemon_unreachable, and the message says so plainly")
    func daemonDown() async {
        let outcome = await client { _ in throw URLError(.cannotConnectToHost) }
            .run(makeRequest(), audio: Data("RIFF".utf8))
        guard case .failure(let error) = outcome else {
            Issue.record("expected a failure"); return
        }
        #expect(error.code == .daemonUnreachable)
    }
}
