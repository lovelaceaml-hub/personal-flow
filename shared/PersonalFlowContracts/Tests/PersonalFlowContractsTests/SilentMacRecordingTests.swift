import Foundation
import Testing
@testable import PersonalFlowContracts

/// A transcriber given silence invents words. On the Mac nothing else stands between a silent
/// recording and a paste, so the coordinator does not send one. It may be a soft voice, so the
/// recording is kept and sent when the person asks again.
@Suite("A silent recording on the Mac")
struct SilentMacRecordingTests {
    /// A 16 kHz mono recording from made-up samples.
    private static func wav(_ samples: [Int16]) -> Data {
        func u32(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(v).littleEndian) { Data($0) } }
        func u16(_ v: Int) -> Data { withUnsafeBytes(of: UInt16(v).littleEndian) { Data($0) } }
        let body = samples.map(\.littleEndian).withUnsafeBufferPointer { Data(buffer: $0) }
        var d = Data("RIFF".utf8) + u32(36 + body.count)
        d += Data("WAVEfmt ".utf8) + u32(16) + u16(1) + u16(1) + u32(16_000) + u32(32_000) + u16(2) + u16(16)
        d += Data("data".utf8) + u32(body.count) + body
        return d
    }

    private static func tone(seconds: Double, amplitude: Double) -> [Int16] {
        (0..<Int(seconds * 16_000)).map { Int16(amplitude * 32_767 * sin(Double($0) * 2 * .pi * 200 / 16_000)) }
    }

    private static func quiet(seconds: Double) -> [Int16] { Array(repeating: 0, count: Int(seconds * 16_000)) }

    enum Sound: String, CaseIterable, Sendable {
        /// Nothing at all, and a quiet room with a key click just under the line.
        case nothing, roomNoise
        /// A few soft words in eight seconds, softer than the quietest measured voice, and half a second of a normal one.
        case softSentence, shortWord

        var samples: [Int16] {
            switch self {
            case .nothing: SilentMacRecordingTests.quiet(seconds: 2)
            case .roomNoise:
                (0..<32_000).map { Int16(($0 * 7_919) % 201 - 100) } + SilentMacRecordingTests.tone(seconds: 0.02, amplitude: 0.024)
            case .softSentence:
                SilentMacRecordingTests.quiet(seconds: 3.7) + SilentMacRecordingTests.tone(seconds: 0.6, amplitude: 0.035)
                    + SilentMacRecordingTests.quiet(seconds: 3.7)
            case .shortWord: SilentMacRecordingTests.tone(seconds: 0.5, amplitude: 0.2)
            }
        }
    }

    /// A live stream that ends with an error: it broke, or it heard no speech.
    private final class FailedStream: RealtimeTranscriptionStreamer {
        let code: String
        init(_ code: String = "stream_failed") { self.code = code }
        func start() async {}
        func enqueuePCM16_16kHz(_ data: Data) {}
        func finish(timeoutSeconds: TimeInterval) async throws -> TranscriptionResult {
            throw CloudError(code: code, message: "No speech was heard in this recording.", retryable: code != "no_speech")
        }
        func cancel() {}
    }

    /// A coordinator with an OpenAI key and no live service. The transcriber answers "Thank you." to
    /// anything, as one does when it is given silence.
    private func withCoordinator(
        _ sound: Sound,
        _ body: (DictationCoordinator, FlowDatabase, URL, ScriptedTransport) async throws -> Void
    ) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pf-silent-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try FlowDatabase(rootDirectory: root)
        let audio = root.appendingPathComponent("capture.wav")
        try Self.wav(sound.samples).write(to: audio)
        let transport = ScriptedTransport { request in
            if request.url?.absoluteString.contains("/audio/transcriptions") == true {
                return HTTPResponse(statusCode: 200, data: Data(#"{"text":"Thank you."}"#.utf8))
            }
            return HTTPResponse(statusCode: 200, data: Data(
                #"{"choices":[{"message":{"content":"Thank you."},"finish_reason":"stop"}]}"#.utf8))
        }
        let vault = KeychainVault(backend: FlakyKeychain(CloudConfig(openAIKey: "o", realtimeStreamingEnabled: false)),
                                  accessGroup: nil)
        try await body(DictationCoordinator(database: db, vault: vault, transport: transport), db, audio, transport)
    }

    private func uploads(_ transport: ScriptedTransport) -> Int {
        transport.requests.filter { $0.url?.absoluteString.contains("/audio/transcriptions") == true }.count
    }

    @Test("The made-up sounds are what their names say")
    func soundsAreWhatTheyClaim() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pf-sounds-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func peak(_ sound: Sound) throws -> Float {
            let url = folder.appendingPathComponent(sound.rawValue + ".wav")
            try Self.wav(sound.samples).write(to: url)
            return try #require(RecordedSound.peak(url))
        }
        #expect(try peak(.nothing) == 0)
        #expect(try peak(.roomNoise) < RecordedSound.quietPeak)
        #expect(try peak(.softSentence) >= RecordedSound.quietPeak)
        #expect(try peak(.shortWord) >= RecordedSound.quietPeak)
        // The check used after a live service says "no speech" asks for more than a peak. It would turn
        // both of these away, which is why it is not the rule before an upload.
        for sound in [Sound.softSentence, .shortWord] {
            let url = folder.appendingPathComponent(sound.rawValue + ".wav")
            #expect(!RecordedSound.mayHoldSpeech(url))
        }
        let unreadable = folder.appendingPathComponent("unreadable.wav")
        try Data("RIFFdemo".utf8).write(to: unreadable)
        #expect(RecordedSound.peak(unreadable) == nil)
    }

    @Test("Silence is not sent, nothing comes back to paste, and the recording waits for Retry", arguments: [Sound.nothing, .roomNoise])
    func silenceIsNotSent(sound: Sound) async throws {
        try await withCoordinator(sound) { coordinator, db, audio, transport in
            do {
                let result = try await coordinator.processRecording(requestID: "held", audioURL: audio, source: .macDictation, durationMS: 2000)
                Issue.record("Words nobody said came back: \(result.text)")
            } catch let error as CloudError {
                #expect(error.code == "audio_quiet")
                // The Mac offers Retry for an error that can be retried.
                #expect(error.retryable)
            }
            #expect(uploads(transport) == 0)
            // Kept like any recording that was not transcribed: listed, and never removed for its age.
            let item = try #require(db.historyItem(id: "held"))
            #expect(item.state == .failedRetryable)
            #expect(item.errorCode == "audio_quiet")
            #expect(item.needsRetry)
            #expect(db.historyNeedingAttention().map(\.id) == ["held"])
            let stored = try #require(item.audioRelPath)
            try db.runRetentionSweep(audioDays: 0, historyDays: 0)
            #expect(FileManager.default.fileExists(atPath: db.recordingsDirectory.appendingPathComponent(stored).path))
        }
    }

    @Test("A soft sentence and a short word still go through", arguments: [Sound.softSentence, .shortWord])
    func realSpeechIsSent(sound: Sound) async throws {
        try await withCoordinator(sound) { coordinator, _, audio, transport in
            let result = try await coordinator.processRecording(audioURL: audio, source: .macDictation, durationMS: 2000)
            #expect(result.text == "Thank you.")
            #expect(uploads(transport) == 1)
        }
    }

    /// The code of the error a call ends with, or nil when it returned.
    private func failure(_ call: () async throws -> Void) async -> String? {
        do { try await call() } catch let error as CloudError { return error.code } catch { return "other" }
        return nil
    }

    @Test("Retry in Records sends a recording that was held back")
    func retryInRecordsSendsIt() async throws {
        try await withCoordinator(.roomNoise) { coordinator, db, audio, transport in
            #expect(await failure { _ = try await coordinator.processRecording(
                requestID: "held", audioURL: audio, source: .macDictation, durationMS: 2000) } == "audio_quiet")
            #expect(uploads(transport) == 0)
            let result = try await coordinator.retryFailedItem(id: "held")
            #expect(result.text == "Thank you.")
            #expect(uploads(transport) == 1)
            #expect(db.historyItem(id: "held")?.state == .delivered)
        }
    }

    @Test("Asking again for the same recording sends it, as Retry on the Mac's pill does")
    func askingAgainSendsIt() async throws {
        try await withCoordinator(.roomNoise) { coordinator, db, audio, transport in
            let stored = { db.recordingsDirectory.appendingPathComponent(db.historyItem(id: "held")?.audioRelPath ?? "") }
            #expect(await failure { _ = try await coordinator.processRecording(
                requestID: "held", audioURL: audio, source: .macDictation, durationMS: 2000) } == "audio_quiet")
            #expect(uploads(transport) == 0)
            // The pill sends the same request once more, with the file the first attempt stored.
            let result = try await coordinator.processRecording(requestID: "held", audioURL: stored(), source: .macDictation, durationMS: 2000)
            #expect(result.text == "Thank you.")
            #expect(uploads(transport) == 1)
        }
    }

    @Test("The everyday case: live transcription heard no speech, so nothing is sent, pasted or left to deal with",
          arguments: [Sound.nothing, .roomNoise])
    func liveSilenceLeavesNothingToDo(sound: Sound) async throws {
        try await withCoordinator(sound) { coordinator, db, audio, transport in
            #expect(await failure { _ = try await coordinator.processRecording(
                requestID: "hold", audioURL: audio, source: .macDictation, durationMS: 2000,
                activeStreamer: FailedStream("no_speech")) } == "no_speech")
            #expect(uploads(transport) == 0)
            let item = try #require(db.historyItem(id: "hold"))
            #expect(item.state == .cancelled)
            #expect(item.errorCode == "no_speech")
            #expect(!item.needsRetry)
            #expect(db.historyNeedingAttention().isEmpty)
        }
    }

    @Test("After a live stream failed, silence is held back and a voice is sent")
    func afterAFailedStream() async throws {
        try await withCoordinator(.nothing) { coordinator, db, audio, transport in
            #expect(await failure { _ = try await coordinator.processRecording(
                requestID: "held", audioURL: audio, source: .macDictation, durationMS: 2000, activeStreamer: FailedStream()) } == "audio_quiet")
            #expect(uploads(transport) == 0)
            #expect(db.historyItem(id: "held")?.state == .failedRetryable)
        }
        try await withCoordinator(.shortWord) { coordinator, _, audio, transport in
            let result = try await coordinator.processRecording(audioURL: audio, source: .macDictation, durationMS: 2000,
                                                                activeStreamer: FailedStream())
            #expect(result.text == "Thank you.")
            #expect(uploads(transport) == 1)
        }
    }

    @Test("A silent Quick Note on the Mac makes no note until Retry")
    func silentQuickNote() async throws {
        try await withCoordinator(.nothing) { coordinator, db, audio, transport in
            #expect(await failure { _ = try await coordinator.processRecording(
                requestID: "note", audioURL: audio, source: .macDictation, durationMS: 2000, saveToNotes: true) } == "audio_quiet")
            #expect(uploads(transport) == 0)
            #expect(db.listNotes().isEmpty)
            #expect(db.historyItem(id: "note")?.source == .macNote)
            _ = try await coordinator.retryFailedItem(id: "note")
            #expect(db.listNotes().count == 1)
        }
    }

    @Test("A spoken instruction for selected text that holds no sound ends as no speech, and is not sent")
    func silentInstructionIsNotSent() async throws {
        try await withCoordinator(.nothing) { coordinator, _, audio, transport in
            // Its caller deletes the recording, so there is nothing to keep or retry.
            #expect(await failure { _ = try await coordinator.processCommand(
                audioURL: audio, selectionText: "A made-up sentence to change.") } == "no_speech")
            #expect(uploads(transport) == 0)
        }
    }

    @Test("The keyboard and the iPhone check before they get here, so their recordings are sent as before",
          arguments: [AudioSourceKind.iPhoneKeyboard, .iPhoneApp, .iPhoneNote])
    func iPhoneRecordingsAreNotCheckedHere(source: AudioSourceKind) async throws {
        try await withCoordinator(.nothing) { coordinator, _, audio, transport in
            let result = try await coordinator.processRecording(audioURL: audio, source: source, durationMS: 2000)
            #expect(result.text == "Thank you.")
            #expect(uploads(transport) == 1)
        }
    }

    @Test("A recording that cannot be read is sent as before")
    func unreadableRecordingIsSent() async throws {
        try await withCoordinator(.nothing) { coordinator, _, audio, transport in
            try Data("RIFFdemo".utf8).write(to: audio)
            let result = try await coordinator.processRecording(audioURL: audio, source: .macDictation, durationMS: 2000)
            #expect(result.text == "Thank you.")
            #expect(uploads(transport) == 1)
        }
    }
}
