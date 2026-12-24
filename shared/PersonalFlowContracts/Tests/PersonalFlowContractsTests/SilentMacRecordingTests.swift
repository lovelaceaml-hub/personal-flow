import Foundation
import Testing
@testable import PersonalFlowContracts

/// A transcriber given silence invents words. On the Mac nothing else stands between a silent
/// recording and a paste, so the coordinator does not send one.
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
        /// Nothing at all, and a quiet room with a key click, as loud as the loudest measured silence.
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

    private final class FailedStream: RealtimeTranscriptionStreamer {
        func start() async {}
        func enqueuePCM16_16kHz(_ data: Data) {}
        func finish(timeoutSeconds: TimeInterval) async throws -> TranscriptionResult {
            throw CloudError(code: "stream_failed", message: "", retryable: true)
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

    @Test("Silence is not sent, nothing comes back to paste, and the recording is kept", arguments: [Sound.nothing, .roomNoise])
    func silenceIsNotSent(sound: Sound) async throws {
        try await withCoordinator(sound) { coordinator, db, audio, transport in
            do {
                let result = try await coordinator.processRecording(requestID: "held", audioURL: audio, source: .macDictation, durationMS: 2000)
                Issue.record("Words nobody said came back: \(result.text)")
            } catch let error as CloudError {
                #expect(error.code == "no_speech")
            }
            #expect(uploads(transport) == 0)
            let item = try #require(db.historyItem(id: "held"))
            #expect(item.state == .cancelled)
            #expect(item.errorCode == "no_speech")
            #expect(item.canRetry)
            #expect(!item.needsRetry)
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

    @Test("Retry sends a recording that was held back")
    func retrySendsItAnyway() async throws {
        try await withCoordinator(.roomNoise) { coordinator, _, audio, transport in
            _ = try? await coordinator.processRecording(requestID: "held", audioURL: audio, source: .macDictation, durationMS: 2000)
            #expect(uploads(transport) == 0)
            let result = try await coordinator.retryFailedItem(id: "held")
            #expect(result.text == "Thank you.")
            #expect(uploads(transport) == 1)
        }
    }

    @Test("Silence after a live stream failed is not sent either")
    func silenceAfterAFailedStream() async throws {
        try await withCoordinator(.nothing) { coordinator, _, audio, transport in
            await #expect(throws: CloudError.self) {
                try await coordinator.processRecording(audioURL: audio, source: .macDictation, durationMS: 2000,
                                                       activeStreamer: FailedStream())
            }
            #expect(uploads(transport) == 0)
        }
    }

    @Test("A spoken instruction for selected text that holds no sound is not sent")
    func silentInstructionIsNotSent() async throws {
        try await withCoordinator(.nothing) { coordinator, _, audio, transport in
            await #expect(throws: CloudError.self) {
                try await coordinator.processCommand(audioURL: audio, selectionText: "A made-up sentence to change.")
            }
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
