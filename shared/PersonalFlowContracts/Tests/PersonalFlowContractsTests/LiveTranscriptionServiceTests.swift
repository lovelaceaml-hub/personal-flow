import Foundation
import Testing
@testable import PersonalFlowContracts

/// Live words come from Deepgram only. OpenAI still transcribes a saved recording.
@Suite("Live words need Deepgram")
struct LiveTranscriptionServiceTests {
    private func makeCoordinator(_ config: CloudConfig, transcript: String = "The saved recording was sent as a file.")
        throws -> (DictationCoordinator, ScriptedTransport, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pf-live-\(UUID().uuidString)")
        let db = try FlowDatabase(rootDirectory: folder)
        let vault = KeychainVault(backend: FlakyKeychain(config), accessGroup: nil)
        let transport = ScriptedTransport { request in
            if request.url?.absoluteString.contains("/audio/transcriptions") == true {
                return HTTPResponse(statusCode: 200, data: Data(#"{"text":"\#(transcript)"}"#.utf8))
            }
            return HTTPResponse(statusCode: 200, data: Data(
                #"{"choices":[{"message":{"content":"\#(transcript)"},"finish_reason":"stop"}]}"#.utf8))
        }
        return (DictationCoordinator(database: db, vault: vault, transport: transport), transport, folder)
    }

    @Test("With an OpenAI key and no Deepgram key there is no live stream, and the recording is sent as a file")
    func openAIKeyAloneTranscribesTheSavedRecording() async throws {
        let (coordinator, transport, folder) = try makeCoordinator(CloudConfig(openAIKey: "test-key", realtimeStreamingEnabled: true))
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(coordinator.startStreamingSession() == nil)

        let recording = folder.appendingPathComponent("spoken.wav")
        try Data("RIFFdemo".utf8).write(to: recording)
        let result = try await coordinator.processRecording(audioURL: recording, source: .macDictation, durationMS: 1500)
        #expect(result.text == "The saved recording was sent as a file.")
        #expect(result.item.asrModel == "gpt-transcribe")
        let sent = transport.requests.filter { $0.url?.absoluteString.contains("/audio/transcriptions") == true }
        #expect(sent.count == 1)
        #expect(sent.first?.url?.host() == "api.openai.com")
    }

    @Test("Live transcription switched off starts no stream, whichever keys are saved")
    func switchedOffStartsNoStream() throws {
        let (coordinator, _, folder) = try makeCoordinator(
            CloudConfig(openAIKey: "test-key", deepgramKey: "test-key", realtimeStreamingEnabled: false))
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(coordinator.startStreamingSession() == nil)
    }

    @Test("Every model name an installed version may have saved still sends the recording to the current model",
          arguments: ["gpt-4o-transcribe", "gpt-4o-transcribe-2025-03-20", "gpt-live-transcribe"])
    func savedModelNamesStillWork(saved: String) throws {
        let config = try JSONDecoder().decode(CloudConfig.self, from: Data(#"{"openAIKey":"test-key","openAIASRModel":"\#(saved)"}"#.utf8))
        #expect(config.openAIASRModel == saved)
        #expect(config.openAIFileASRModel == "gpt-transcribe")
    }

    @Test("A config saved before the model was stored, or with a name chosen by hand, still decodes")
    func olderAndCustomConfigsDecode() throws {
        let old = try JSONDecoder().decode(CloudConfig.self, from: Data(#"{"openAIKey":"test-key","realtimeStreamingEnabled":true}"#.utf8))
        #expect(old.openAIASRModel == "gpt-4o-transcribe")
        #expect(old.openAIFileASRModel == "gpt-transcribe")
        #expect(old.realtimeStreamingEnabled)
        let custom = try JSONDecoder().decode(CloudConfig.self, from: Data(#"{"openAIKey":"test-key","openAIASRModel":"another-model"}"#.utf8))
        #expect(custom.openAIFileASRModel == "another-model")
    }

    @Test("History rows written by the removed live service are read back as they were",
          arguments: ["gpt-4o-transcribe+realtime", "gpt-4o-transcribe+fullpass", "gpt-transcribe+fullpass"])
    func oldHistoryRowsKeepTheirModelName(model: String) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pf-rows-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try FlowDatabase(rootDirectory: folder)
        var item = HistoryItem(source: .iPhoneKeyboard, state: .delivered, deliveredText: "A made-up sentence.", wordCount: 3)
        item.asrModel = model
        try db.upsertHistory(item)
        let saved = try #require(db.historyItem(id: item.id))
        #expect(saved.asrModel == model)
        #expect(saved.state == .delivered)
        #expect(db.listHistory().map(\.id) == [item.id])
    }
}
