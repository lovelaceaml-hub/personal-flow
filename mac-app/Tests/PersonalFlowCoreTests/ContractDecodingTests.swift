import Foundation
import Testing
@testable import PersonalFlowCore

/// These read the REAL golden fixtures in `contracts/fixtures/`, not a copy — same technique
/// as `shared/PersonalFlowContracts/Tests`. A fixture the Mac app stops being able to decode
/// must fail the build; that is the entire point of the cross-language canon.
enum Repo {
    /// .../personal-flow/mac-app/Tests/PersonalFlowCoreTests/<this file>
    static let root: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { url.deleteLastPathComponent() }
        return url
    }()

    static func fixtureURL(_ name: String) -> URL {
        root.appendingPathComponent("contracts/fixtures/\(name)", isDirectory: false)
    }

    static func fixture(_ name: String) throws -> Data {
        let url = fixtureURL(name)
        #expect(FileManager.default.fileExists(atPath: url.path), "missing golden fixture at \(url.path)")
        return try Data(contentsOf: url)
    }
}

@Suite("/api/dictate response vs the frozen golden fixtures")
struct ContractDecodingTests {

    @Test("dictate_response_ok.json decodes with every field intact")
    func decodesOK() throws {
        let response = try JSONDecoder().decode(DictateResponse.self, from: try Repo.fixture("dictate_response_ok.json"))

        #expect(response.requestID == UUID(uuidString: "6f1c9c1e-2b7a-4c1e-9b1a-7c3d2e4f5a6b"))
        #expect(response.text == "Sounds good, see you at seven.")
        #expect(response.rawText == "sounds good see you at seven")
        #expect(response.polished == true)
        #expect(response.polishSkippedReason == nil)
        #expect(response.asrModel == "parakeet-v3")
        #expect(response.polishModel == "qwen-short")
        #expect(response.timingsMS == DictateTimings(queueWait: 12, asr: 480, vocab: 1, polish: 610, total: 1103))
        #expect(response.historyID == 42)
    }

    @Test("dictate_response_fallback.json decodes — the deadline path is a 200, not an error")
    func decodesFallback() throws {
        let response = try JSONDecoder().decode(
            DictateResponse.self, from: try Repo.fixture("dictate_response_fallback.json")
        )

        #expect(response.polished == false)
        #expect(response.polishSkippedReason == .deadline)
        #expect(response.polishModel == nil)
        // The fallback carries the deterministic newline conversion; raw_text still shows
        // the spoken command. Both matter: one is pasted, one is kept in history.
        #expect(response.text == "First point.\nSecond point.")
        #expect(response.rawText == "First point. New line. Second point.")
        #expect(response.timingsMS.polish == 2500)
    }

    @Test("dictate_response_error.json decodes into a showable error")
    func decodesError() throws {
        let body = try JSONDecoder().decode(APIErrorBody.self, from: try Repo.fixture("dictate_response_error.json"))

        #expect(body.error.code == .asrFailure)
        #expect(body.error.retryable == true)
        #expect(body.error.requestID == UUID(uuidString: "b7d2a911-4c63-4f2e-8a0d-1e9f6c3b5a84"))
        #expect(body.error.message.isEmpty == false)
        #expect(body.error.userAction.isEmpty == false)

        // What the app actually acts on keeps every field, including the next action.
        let error = DictationError(body.error)
        #expect(error.code == .asrFailure)
        #expect(error.retryable == true)
        #expect(error.userAction == body.error.userAction)
    }

    @Test("the JSON key sets are exactly the contract's key sets, including explicit nulls")
    func keysMatchContract() throws {
        for name in ["dictate_response_ok.json", "dictate_response_fallback.json"] {
            let object = try #require(
                try JSONSerialization.jsonObject(with: try Repo.fixture(name)) as? [String: Any]
            )
            #expect(Set(object.keys) == [
                "request_id", "text", "raw_text", "polished", "polish_skipped_reason",
                "asr_model", "polish_model", "timings_ms", "history_id"
            ], "unexpected key set in \(name)")

            let timings = try #require(object["timings_ms"] as? [String: Any])
            #expect(Set(timings.keys) == ["queue_wait", "asr", "vocab", "polish", "total"])

            // Re-encoding must produce the same keys — catches a renamed CodingKey, and
            // catches a nil silently dropping its key (which is why encode() is hand-written).
            let decoded = try JSONDecoder().decode(DictateResponse.self, from: try Repo.fixture(name))
            let reencoded = try #require(
                try JSONSerialization.jsonObject(with: try JSONEncoder().encode(decoded)) as? [String: Any]
            )
            #expect(Set(reencoded.keys) == Set(object.keys), "re-encoding \(name) changed the key set")
        }

        let errorObject = try #require(
            try JSONSerialization.jsonObject(with: try Repo.fixture("dictate_response_error.json")) as? [String: Any]
        )
        let error = try #require(errorObject["error"] as? [String: Any])
        #expect(Set(errorObject.keys) == ["error"])
        #expect(Set(error.keys) == ["code", "message", "request_id", "retryable", "user_action"])
    }

    @Test("round-trips through encode/decode unchanged")
    func roundTrips() throws {
        for name in ["dictate_response_ok.json", "dictate_response_fallback.json"] {
            let original = try JSONDecoder().decode(DictateResponse.self, from: try Repo.fixture(name))
            let again = try JSONDecoder().decode(DictateResponse.self, from: try JSONEncoder().encode(original))
            #expect(again == original, "\(name) did not survive a round trip")
        }
    }

    @Test("a truncated or reshaped body fails to decode rather than pasting something wrong")
    func malformedBodiesAreRejected() throws {
        // Missing `text` — a body the client must refuse, not paste an empty string from.
        let missingText = Data("""
        {"request_id":"6f1c9c1e-2b7a-4c1e-9b1a-7c3d2e4f5a6b","raw_text":"x","polished":true,
         "polish_skipped_reason":null,"asr_model":"parakeet-v3","polish_model":"qwen-short",
         "timings_ms":{"queue_wait":1,"asr":1,"vocab":1,"polish":1,"total":4},"history_id":1}
        """.utf8)
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(DictateResponse.self, from: missingText)
        }

        // A timing stage that reports null instead of 0 is a contract break, and must be
        // loud. (Coordination note for the daemon: emit 0 for a stage that did not run.)
        let nullTiming = Data("""
        {"request_id":"6f1c9c1e-2b7a-4c1e-9b1a-7c3d2e4f5a6b","text":"x","raw_text":"x","polished":false,
         "polish_skipped_reason":"disabled","asr_model":"parakeet-v3","polish_model":null,
         "timings_ms":{"queue_wait":1,"asr":1,"vocab":1,"polish":null,"total":4},"history_id":1}
        """.utf8)
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(DictateResponse.self, from: nullTiming)
        }

        // An unknown polish_skipped_reason is a contract break too, not a shrug.
        let unknownReason = Data("""
        {"request_id":"6f1c9c1e-2b7a-4c1e-9b1a-7c3d2e4f5a6b","text":"x","raw_text":"x","polished":false,
         "polish_skipped_reason":"because_i_said_so","asr_model":"parakeet-v3","polish_model":null,
         "timings_ms":{"queue_wait":1,"asr":1,"vocab":1,"polish":0,"total":4},"history_id":1}
        """.utf8)
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(DictateResponse.self, from: unknownReason)
        }
    }

    @Test("every code in the taxonomy has a named constant, and unknown codes still decode")
    func errorTaxonomyIsComplete() throws {
        let expected = [
            "invalid_request", "request_conflict", "unsupported_audio", "audio_corrupt", "audio_too_long",
            "microphone_denied", "accessibility_denied", "keyboard_full_access_off", "app_group_unavailable",
            "daemon_unreachable", "model_missing", "ffmpeg_missing", "asr_failure", "polish_failed",
            "polish_timeout", "worker_crashed", "out_of_memory", "busy_timeout",
            "cancelled", "stale_request", "queue_expired", "session_dead", "network_unreachable",
            "secure_input_active", "pasteboard_changed", "command_rejected", "no_selection",
            "unauthorized", "pairing_expired", "profile_expiring", "profile_expired", "install_failed"
        ]
        #expect(Set(ErrorCode.contractCodes.map(\.rawValue)) == Set(expected))

        // A daemon that grows a new code must not break the app's ability to SHOW the error.
        let future = try JSONDecoder().decode(ErrorCode.self, from: Data("\"some_future_code\"".utf8))
        #expect(future.rawValue == "some_future_code")
        #expect(ErrorCode.contractCodes.contains(future) == false)
    }
}
