import Foundation
import Testing
@testable import PersonalFlowContracts

/// Only Claude writes the styles that rewrite. Nothing here reaches a provider.
@Suite("Styles that rewrite are written by Claude", .allStylesReleased)
struct StylesByClaudeTests {
    private let said = "um tell Omar that the the boxes come at 4 on Friday"
    private let rewritten = "Please tell Omar that the boxes come at 4 on Friday."
    private let cleaned = "Tell Omar that the boxes come at 4 on Friday."
    private static let all = CloudConfig(openAIKey: "o", anthropicKey: "a", groqKey: "g")

    private enum Claude { case answers, fails(Int), hangs, isCutOff }

    /// Claude rewrites or fails. Every other service cleans up, unless it is down too.
    private func write(_ style: String, _ claude: Claude, config: CloudConfig = all, isOtherDown: Bool = false, again: Bool = false)
        async throws -> (result: DictationPipelineResult, sent: ScriptedTransport, notice: String?) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (said, rewritten, cleaned) = (said, rewritten, cleaned)
        let transport = ScriptedTransport { request in
            func json(_ body: [String: Any], _ status: Int = 200) throws -> HTTPResponse { HTTPResponse(statusCode: status, data: try JSONSerialization.data(withJSONObject: body)) }
            if request.url?.path.contains("transcriptions") == true { return try json(["text": said]) }
            if request.url?.host() == "api.anthropic.com" {
                switch claude {
                case .answers: return try json(["content": [["type": "text", "text": rewritten]], "stop_reason": "end_turn"])
                case .fails(let status): return try json(["error": ["message": "down"]], status)
                case .hangs: try await Task.sleep(for: .seconds(30)); throw CancellationError()
                case .isCutOff: return try json(["content": [["type": "text", "text": "Please tell"]], "stop_reason": "max_tokens"])
                }
            }
            if isOtherDown { return try json(["error": ["message": "down"]], 500) }
            return try json(["choices": [["message": ["content": cleaned], "finish_reason": "stop"]]])
        }
        let database = try FlowDatabase(rootDirectory: root)
        let coordinator = DictationCoordinator(database: database, vault: KeychainVault(readOnly: config), transport: transport, polishLimit: { _ in 2 })
        if again {
            let item = HistoryItem(source: .macDictation, state: .delivered, rawText: said, deliveredText: said)
            try database.upsertHistory(item)
            return (try await coordinator.restyle(itemID: item.id, styleID: style), transport, nil)
        }
        let audio = root.appendingPathComponent("a.wav")
        try testWAV(seconds: 1).write(to: audio)
        let result = try await coordinator.processRecording(audioURL: audio, source: .macDictation, durationMS: 1_000, toneOverrideID: style)
        return (result, transport, coordinator.notice(for: result))
    }

    /// The services that were asked to write, in order.
    private func writers(_ sent: ScriptedTransport) -> [String] {
        sent.requests.filter { $0.url?.path.contains("transcriptions") == false }.compactMap { $0.url?.host() }
    }

    @Test("Claude alone is asked for every style that rewrites, with the model that was measured", arguments: ToneProfile.rewriting.subtracting(["own"]).sorted())
    func onlyClaude(_ style: String) async throws {
        var config = Self.all
        // Chosen for cleanup, which it still does.
        config.anthropicPolishModel = "claude-sonnet-5-5"
        let (_, sent, _) = try await write(style, .answers, config: config)
        #expect(writers(sent) == ["api.anthropic.com"])
        #expect(sent.bodies(host: "api.anthropic.com").first?["model"] as? String == "claude-haiku-5-5")
    }

    @Test("Light cleanup asks Groq first, as before")
    func lightCleanup() async throws {
        let (result, sent, notice) = try await write("auto", .answers)
        #expect(writers(sent) == ["api.groq.com"] && result.text == cleaned && notice == nil)
    }

    @Test("Without an answer from Claude the words get light cleanup, and the person hears that the style was not used")
    func fallsBack() async throws {
        for (claude, ending) in [(Claude.fails(500), "was not available."), (.fails(401), "was not available."), (.fails(404), "was not available."), (.fails(429), "was not available."),
                                 (.hangs, "took too long."), (.isCutOff, "stopped partway.")] {
            let (result, sent, notice) = try await write("work", claude)
            #expect(result.text == cleaned && !result.polished, "\(claude)")
            #expect(notice == "Kept your words. Professional \(ending)", "\(claude)")
            #expect(writers(sent) == ["api.anthropic.com", "api.groq.com"], "\(claude)")
            // The request for cleanup is the one Automatic sends, not the style's.
            let system = try #require((sent.bodies(host: "api.groq.com").first?["messages"] as? [[String: Any]])?.first?["content"] as? String)
            #expect(system.hasPrefix(TextPipeline.dictationSystemPrompt) && !system.contains("Professional"))
            #expect(result.item.deliveredText == cleaned && result.item.toneID == "work" && result.item.rawText == said)
        }
    }

    @Test("Without a key for Claude nothing else writes the style either")
    func noClaudeKey() async throws {
        var config = Self.all
        config.anthropicKey = " "
        let (result, sent, notice) = try await write("short", .answers, config: config)
        #expect(result.text == cleaned && notice == "Kept your words. Short was not available." && writers(sent) == ["api.groq.com"])
    }

    @Test("When cleanup fails too, the spoken words are delivered")
    func bothFail() async throws {
        let (result, _, notice) = try await write("work", .fails(500), isOtherDown: true)
        #expect(result.text.contains("Omar") && result.text.contains("Friday") && !result.polished)
        #expect(notice == "Kept your words. Professional was not available.")
    }

    @Test("Writing a saved dictation again changes nothing when Claude does not answer")
    func againChangesNothing() async throws {
        let (result, sent, _) = try await write("work", .fails(500), again: true)
        #expect(result.text == said && result.refusal == .unavailable && writers(sent) == ["api.anthropic.com"])
    }

    @Test("After a failure the next dictation does not wait for Claude again, and a rewrite somebody asks for still tries")
    func passesOverClaudeForAMinute() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (said, cleaned) = (said, cleaned)
        let transport = ScriptedTransport { request in
            func json(_ body: [String: Any], _ status: Int = 200) throws -> HTTPResponse { HTTPResponse(statusCode: status, data: try JSONSerialization.data(withJSONObject: body)) }
            if request.url?.path.contains("transcriptions") == true { return try json(["text": said]) }
            if request.url?.host() == "api.anthropic.com" { return try json(["error": ["message": "down"]], 500) }
            return try json(["choices": [["message": ["content": cleaned], "finish_reason": "stop"]]])
        }
        let database = try FlowDatabase(rootDirectory: root)
        let coordinator = DictationCoordinator(database: database, vault: KeychainVault(readOnly: Self.all), transport: transport)
        let audio = root.appendingPathComponent("a.wav")
        try testWAV(seconds: 1).write(to: audio)
        var item: HistoryItem?
        for _ in 0..<2 {
            let result = try await coordinator.processRecording(audioURL: audio, source: .macDictation, durationMS: 1_000, toneOverrideID: "work")
            #expect(result.text == cleaned && coordinator.notice(for: result) == "Kept your words. Professional was not available.")
            item = result.item
        }
        #expect(writers(transport) == ["api.anthropic.com", "api.groq.com", "api.groq.com"])
        _ = try await coordinator.restyle(itemID: #require(item).id, styleID: "short")
        #expect(writers(transport).last == "api.anthropic.com")
    }

    @Test("No style is released on the iPhone, and each device has its own list", .stylesAsShipped)
    func releasedByDevice() {
        #expect(ToneProfile.releasedOnPhone.isEmpty)
        #if os(macOS)
        #expect(ToneProfile.released == ToneProfile.releasedOnMac)
        #else
        #expect(ToneProfile.released == ToneProfile.releasedOnPhone)
        #endif
        #expect(ToneProfile.releasedOnMac.isSubset(of: ToneProfile.rewriting))
    }
}
