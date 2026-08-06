import Foundation
import PersonalFlowContracts
import Testing
@testable import KeyboardCore

/// One test per defect an independent reviewer found in the Phase 3B build, so none of them
/// can come back quietly. Each name says what went wrong, not what the code does.
@Suite("Phase 3B review regressions")
struct Phase3BReviewTests {

    private func spoolDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("pf-3b-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func spoolWithAudio(_ spool: DictationSpool, id: UUID = UUID()) throws -> UUID {
        try Data("fake wav bytes".utf8).write(to: spool.audioURL(for: id))
        try spool.enqueue(DictateRequest(
            requestID: id, source: .iPhoneKeyboard,
            audioFilename: "\(id.uuidString.lowercased()).wav", createdAt: Date()
        ))
        return id
    }

    /// **The Home tab could never load.** `appendingPathComponent` percent-escapes what it
    /// is given, so `"api/history?limit=100"` became `/api/history%3Flimit=100` and the
    /// daemon answered 404 — with a body that is not the frozen error shape, so it surfaced
    /// as "The Mac answered with HTTP 404 and no explanation."
    @Test("a query string is a query string, not part of the path")
    func queryStringIsNotEscapedIntoThePath() throws {
        let endpoint = try #require(DaemonEndpoint(text: "https://mac.example.ts.net:8444"))
        let url = endpoint.url(path: "api/history", query: ["limit": "100"])

        #expect(url.path == "/api/history")
        #expect(url.query == "limit=100")
        #expect(url.absoluteString.contains("%3F") == false)
        #expect(url.absoluteString == "https://mac.example.ts.net:8444/api/history?limit=100")
    }

    @Test("several query items are ordered, so a URL is reproducible")
    func queryItemsAreOrdered() throws {
        let endpoint = try #require(DaemonEndpoint(text: "https://mac.example.ts.net:8444"))
        #expect(endpoint.url(path: "api/history", query: ["offset": "10", "limit": "5"]).query
            == "limit=5&offset=10")
        // No items at all must not leave a dangling "?"
        #expect(endpoint.url(path: "api/history", query: [:]).absoluteString.hasSuffix("/api/history"))
    }

    /// **A recording was deleted when the Mac refused it.** Any `retryable == false` code —
    /// including `unauthorized`, which a re-pair fixes in seconds — destroyed the audio.
    /// The spool's whole promise is that it does not do that.
    @Test("a refused recording stays on disk; only completion removes it")
    func aRefusalNeverDeletesTheRecording() throws {
        let spool = DictationSpool(directory: spoolDirectory())
        let id = try spoolWithAudio(spool)

        spool.recordAttempt(id, errorCode: "unauthorized")
        #expect(spool.entry(for: id)?.attempts == 1)
        #expect(FileManager.default.fileExists(atPath: spool.audioURL(for: id).path))

        spool.recordAttempt(id, errorCode: "audio_too_long")
        #expect(spool.entry(for: id)?.attempts == 2)
        #expect(FileManager.default.fileExists(atPath: spool.audioURL(for: id).path))

        spool.complete(id)
        #expect(spool.entry(for: id) == nil)
        #expect(FileManager.default.fileExists(atPath: spool.audioURL(for: id).path) == false)
    }

    /// **Two processes drain the keyboard's spool.** "Tap Done, then open Personal Flow to
    /// watch it land" fired the app's retry at the request the keyboard was still uploading:
    /// two POSTs for one `request_id`, racing on a UNIQUE column.
    @Test("an upload in flight is claimed, and the claim expires rather than sticking")
    func inFlightUploadsAreClaimed() throws {
        let spool = DictationSpool(directory: spoolDirectory())
        let id = try spoolWithAudio(spool)
        #expect(spool.entry(for: id)?.isClaimed() == false)

        let start = Date()
        spool.beginAttempt(id, at: start)
        let claimed = try #require(spool.entry(for: id))
        #expect(claimed.isClaimed(now: start.addingTimeInterval(60)))
        // A process killed mid-upload never clears its claim, so the claim has to age out.
        #expect(claimed.isClaimed(now: start.addingTimeInterval(SpooledDictation.claimLifetime + 1)) == false)

        // Finishing an attempt — success or failure — releases it immediately, so a genuine
        // retry does not have to wait out the lifetime.
        spool.recordAttempt(id, errorCode: "daemon_unreachable")
        #expect(spool.entry(for: id)?.isClaimed() == false)
    }

    @Test("a claim survives a round trip through JSON, and an old record decodes without one")
    func claimIsAdditive() throws {
        let request = DictateRequest(
            requestID: UUID(), source: .iPhoneKeyboard, audioFilename: "a.wav", createdAt: Date()
        )
        let encoded = try ContractCoding.encoder.encode(
            SpooledDictation(request: request, inFlightSince: Date())
        )
        #expect(String(decoding: encoded, as: UTF8.self).contains("in_flight_since"))

        // A record written before Phase 3B has no such key. It must still decode.
        let legacy = Data("""
        {"request":{"request_id":"\(request.requestID.uuidString.lowercased())","source":"iphone_keyboard",
        "audio_filename":"a.wav","created_at":"2026-08-06T10:00:00Z","polish_deadline_ms":0},
        "attempts":2,"last_error_code":"daemon_unreachable","last_attempt_at":"2026-08-06T10:01:00Z"}
        """.utf8)
        let decoded = try ContractCoding.decoder.decode(SpooledDictation.self, from: legacy)
        #expect(decoded.attempts == 2)
        #expect(decoded.inFlightSince == nil)
        #expect(decoded.isClaimed() == false)
    }

    /// **The sweep deleted recordings that were still being made.** A capture in progress is
    /// by definition a `.wav` with no `.json` — the keyboard writes the record only when it
    /// stops — so an app launch during those minutes destroyed the file being written into.
    @Test("a lone wav is left alone until it is older than a recording could be")
    func sweepDoesNotDeleteARecordingInProgress() throws {
        let directory = spoolDirectory()
        let spool = DictationSpool(directory: directory)
        let inProgress = directory.appendingPathComponent("\(UUID().uuidString.lowercased()).wav")
        try Data("still being written".utf8).write(to: inProgress)

        #expect(spool.sweep() == 0)
        #expect(FileManager.default.fileExists(atPath: inProgress.path))

        // Past the grace period it really is an orphan, and space is not held forever.
        let later = Date().addingTimeInterval(DictationSpool.orphanGrace + 60)
        #expect(spool.sweep(now: later) == 1)
        #expect(FileManager.default.fileExists(atPath: inProgress.path) == false)
    }

    @Test("the grace period is longer than the longest recording the keyboard allows")
    func graceOutlastsTheRecordingCap() {
        // If this ever inverts, the sweep can delete a recording mid-capture again.
        #expect(DictationSpool.orphanGrace > DictationLimits.maximumRecordingSeconds)
    }

    /// **The keyboard's cap sat exactly on the daemon's limit.** It is polled at 10 Hz, so
    /// the finished file was 240.0–240.2 s and `consumer.py` refuses on `duration > 240`
    /// with `audio_too_long` — four minutes of speech, stopped by our own cap and then
    /// thrown out by the Mac.
    @Test("the recording cap leaves room under the daemon's 240 second limit")
    func capIsUnderTheDaemonsLimit() {
        #expect(DictationLimits.maximumRecordingSeconds < DictationLimits.daemonMaximumSeconds)
        // …but not so far under that it is a different feature.
        #expect(DictationLimits.maximumRecordingSeconds > 200)
        #expect(DictationLimits.minimumRecordingSeconds > 0)
    }
}
