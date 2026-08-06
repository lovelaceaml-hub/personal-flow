import Foundation
import Testing
@testable import PersonalFlowContracts

/// Same rule as `EnvelopeTests`: these read the REAL golden fixtures in
/// `contracts/fixtures/`, so the iPhone's view of `/api/dictate` cannot drift away from
/// the canon that Python and the Mac app also validate against.
private enum Repo {
    static let root: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }()

    static func fixture(_ name: String) throws -> Data {
        let url = root.appendingPathComponent("contracts/fixtures/\(name)", isDirectory: false)
        #expect(FileManager.default.fileExists(atPath: url.path), "missing golden fixture at \(url.path)")
        return try Data(contentsOf: url)
    }
}

@Suite("POST /api/dictate vs the frozen golden fixtures")
struct DictateResponseFixtureTests {

    @Test("dictate_response_ok.json decodes with every field intact")
    func decodesPolishedResponse() throws {
        let response = try JSONDecoder().decode(
            DictateResponse.self, from: try Repo.fixture("dictate_response_ok.json")
        )
        #expect(response.requestID == UUID(uuidString: "6f1c9c1e-2b7a-4c1e-9b1a-7c3d2e4f5a6b"))
        #expect(response.text == "Sounds good, see you at seven.")
        #expect(response.rawText == "sounds good see you at seven")
        #expect(response.polished)
        #expect(response.polishSkippedReason == nil)
        #expect(response.asrModel == "parakeet-v3")
        #expect(response.polishModel == "qwen-short")
        #expect(response.timings.total == 1103)
        #expect(response.historyID == 42)
    }

    @Test("dictate_response_fallback.json — an unpolished answer is still a usable answer")
    func decodesFallbackResponse() throws {
        let response = try JSONDecoder().decode(
            DictateResponse.self, from: try Repo.fixture("dictate_response_fallback.json")
        )
        #expect(!response.polished)
        #expect(response.polishSkippedReason == "deadline")
        #expect(response.polishModel == nil)
        // The deterministic newline pass ran even though polish did not — the whole point
        // of the fallback path.
        #expect(response.text == "First point.\nSecond point.")
    }

    @Test("the JSON key set is exactly the contract's key set")
    func keysMatchContract() throws {
        let raw = try JSONSerialization.jsonObject(with: try Repo.fixture("dictate_response_ok.json"))
        let object = try #require(raw as? [String: Any])
        #expect(Set(object.keys) == [
            "request_id", "text", "raw_text", "polished", "polish_skipped_reason",
            "asr_model", "polish_model", "timings_ms", "history_id"
        ])
        let timings = try #require(object["timings_ms"] as? [String: Any])
        #expect(Set(timings.keys) == ["queue_wait", "asr", "vocab", "polish", "total"])
    }

    @Test("dictate_response_error.json decodes into the error the UI shows")
    func decodesErrorBody() throws {
        let body = try JSONDecoder().decode(
            APIErrorBody.self, from: try Repo.fixture("dictate_response_error.json")
        )
        #expect(body.error.code == "asr_failure")
        #expect(body.error.retryable)
        #expect(body.error.requestID == "b7d2a911-4c63-4f2e-8a0d-1e9f6c3b5a84")

        let error = DictateError.fromBody(body, httpStatus: 500)
        #expect(error.code == "asr_failure")
        #expect(error.httpStatus == 500)
        #expect(error.userAction == "Use Retry from the menu — the audio was kept.")
    }

    @Test("a missing required field fails to decode rather than defaulting")
    func refusesIncompleteBody() throws {
        // "200 with an unparseable body" is the case `invalid_response` exists for. What
        // must never happen is a half-decoded response being treated as text to insert.
        let truncated = Data(#"{"request_id":"6f1c9c1e-2b7a-4c1e-9b1a-7c3d2e4f5a6b","text":"hi"}"#.utf8)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(DictateResponse.self, from: truncated)
        }
    }
}

@Suite("Multipart encoding")
struct MultipartTests {

    private func decoded(_ form: MultipartFormData) -> String {
        String(decoding: form.encoded(), as: UTF8.self)
    }

    @Test("a dictation request carries exactly the fields /api/dictate validates")
    func encodesEveryRequiredField() throws {
        let request = DictateRequest(
            requestID: UUID(uuidString: "ed3f2ff3-7351-4510-8856-c075df224f1e")!,
            source: .iPhoneKeyboard,
            audioFilename: "ed3f2ff3-7351-4510-8856-c075df224f1e.wav",
            createdAt: Date(timeIntervalSince1970: 0)
        )
        let text = decoded(request.multipart(audio: Data("RIFFfake".utf8)))

        #expect(text.contains("name=\"audio\"; filename=\"ed3f2ff3-7351-4510-8856-c075df224f1e.wav\""))
        #expect(text.contains("Content-Type: audio/wav"))
        #expect(text.contains("name=\"request_id\"\r\n\r\ned3f2ff3-7351-4510-8856-c075df224f1e"))
        #expect(text.contains("name=\"source\"\r\n\r\niphone_keyboard"))
        #expect(text.contains("name=\"polish\"\r\n\r\nauto"))
        // 0 = wait for it. A phone has no blinking cursor to protect.
        #expect(text.contains("name=\"polish_deadline_ms\"\r\n\r\n0"))
    }

    @Test("the body is terminated with the closing boundary")
    func closesTheBody() throws {
        var form = MultipartFormData(boundary: "BOUNDARY")
        form.addField(name: "a", value: "1")
        #expect(decoded(form).hasSuffix("--BOUNDARY--\r\n"))
        #expect(form.contentType == "multipart/form-data; boundary=BOUNDARY")
    }

    @Test("binary audio survives encoding byte for byte")
    func doesNotCorruptBinary() throws {
        // Raw PCM contains every byte value including 0x00 and 0x0D0A. Encoding it as
        // anything other than bytes would corrupt the audio silently — the transcript
        // would just be wrong, with nothing to point at.
        let audio = Data((0...255).map { UInt8($0) })
        var form = MultipartFormData(boundary: "B")
        form.addFile(name: "audio", filename: "a.wav", mimeType: "audio/wav", data: audio)
        let encoded = form.encoded()

        let header = Data("Content-Type: audio/wav\r\n\r\n".utf8)
        let start = try #require(encoded.range(of: header)).upperBound
        #expect(encoded.subdata(in: start..<(start + audio.count)) == audio)
    }

    @Test("mime type follows the extension the daemon routes on")
    func mimeTypes() {
        #expect(DictateRequest.mimeType(for: "a.wav") == "audio/wav")
        #expect(DictateRequest.mimeType(for: "a.m4a") == "audio/mp4")
        #expect(DictateRequest.mimeType(for: "a.WAV") == "audio/wav")
        #expect(DictateRequest.mimeType(for: "a.bin") == "application/octet-stream")
    }
}

@Suite("Spooled requests survive an app restart")
struct DictateRequestPersistenceTests {

    @Test("a request round-trips through JSON unchanged")
    func roundTrips() throws {
        let request = DictateRequest(
            requestID: UUID(),
            source: .iPhoneApp,
            audioFilename: "x.wav",
            createdAt: Date(timeIntervalSince1970: 1_770_000_000),
            polishDeadlineMS: 0,
            offlineText: "typed on device"
        )
        let data = try ContractCoding.encoder.encode(request)
        #expect(try ContractCoding.decoder.decode(DictateRequest.self, from: data) == request)
    }

    @Test("the retry keeps the same request id — that is what makes it idempotent")
    func retryIsIdempotent() throws {
        let id = UUID()
        let first = DictateRequest(requestID: id, source: .iPhoneKeyboard,
                                   audioFilename: "\(id.uuidString.lowercased()).wav",
                                   createdAt: Date())
        let replayed = try ContractCoding.decoder.decode(
            DictateRequest.self, from: try ContractCoding.encoder.encode(first)
        )
        // Same id + same audio -> /api/dictate returns the ORIGINAL rather than making a
        // second dictation. A fresh id here would duplicate his history on every retry.
        #expect(replayed.requestID == id)
    }

    @Test("only the filename is stored, never an absolute path")
    func storesFilenameOnly() throws {
        let request = DictateRequest(requestID: UUID(), source: .iPhoneApp,
                                     audioFilename: "abc.wav", createdAt: Date())
        // iOS moves the app container between launches. An absolute path written today is
        // a dead path tomorrow, which would lose exactly the recordings the spool exists
        // to protect.
        #expect(!request.audioFilename.contains("/"))
    }
}
