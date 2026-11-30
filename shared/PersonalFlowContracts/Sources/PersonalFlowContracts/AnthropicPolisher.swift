import Foundation

public struct PolishOutput: Sendable, Equatable {
    public let text: String
    public let model: String
    public let durationMS: Int
    public let usedFallbackProvider: Bool
    public let finishReason: String?

    public var isTruncated: Bool {
        finishReason == "length" || finishReason == "max_tokens"
    }
}

public final class AnthropicPolisher: Sendable {
    private let transport: CloudHTTPTransport
    private let anthropicURL = URL(string: "https://api.anthropic.com/v1/messages")!
    private let openAIChatURL = URL(string: "https://api.openai.com/v1/chat/completions")!
    private let groqChatURL = URL(string: "https://api.groq.com/openai/v1/chat/completions")!

    public init(transport: CloudHTTPTransport = URLSessionCloudTransport()) {
        self.transport = transport
    }

    public func prewarm(config: CloudConfig) async {
        if config.hasAnthropicKey {
            await transport.prewarm(
                url: anthropicURL,
                headers: ["x-api-key": config.anthropicKey, "anthropic-version": "2023-06-01"]
            )
        } else if config.hasGroqKey && config.groqTurboEnabled {
            await transport.prewarm(
                url: URL(string: "https://api.groq.com/openai/v1/models")!,
                headers: ["Authorization": "Bearer \(config.groqKey)"]
            )
        } else if config.hasASRKey {
            await transport.prewarm(
                url: URL(string: "https://api.openai.com/v1/models")!,
                headers: ["Authorization": "Bearer \(config.openAIKey)"]
            )
        }
    }

    // MARK: - Dictation Polish

    public func polishDictation(
        text: String,
        tone: ToneProfile?,
        vocabularyHint: String,
        context: FieldContext?,
        config: CloudConfig
    ) async throws -> PolishOutput {
        let system = buildDictationSystemPrompt(tone: tone, vocabularyHint: vocabularyHint, context: context)
        var turns: [(role: String, content: String)] = []
        for ex in TextPipeline.dictationFewShot {
            turns.append(("user", ex.user))
            turns.append(("assistant", ex.assistant))
        }
        turns.append(("user", text))

        let raw = try await runWithFailover(
            system: system,
            messages: turns,
            maxTokens: max(512, min(4096, text.count * 2)),
            anthropicKey: config.anthropicKey,
            anthropicModel: config.anthropicPolishModel,
            groqKey: config.groqTurboEnabled ? config.groqKey : "",
            openAIKey: config.openAIKey,
            openAIModel: config.openAIFallbackPolishModel
        )
        let cleaned = TextPipeline.cleanDictationOutput(raw.text, fallback: text)
        return PolishOutput(
            text: cleaned,
            model: raw.model,
            durationMS: raw.durationMS,
            usedFallbackProvider: raw.usedFallbackProvider,
            finishReason: raw.finishReason
        )
    }

    // MARK: - Command Mode & Transforms

    public func rewriteSelection(
        instruction: String,
        selection: String,
        vocabularyHint: String,
        config: CloudConfig
    ) async throws -> PolishOutput {
        var system = TextPipeline.commandSystemPrompt
        if !vocabularyHint.isEmpty {
            system += "\n- These spellings are already correct and must be kept exactly as written: \(vocabularyHint)."
        }

        var turns: [(role: String, content: String)] = []
        for ex in TextPipeline.commandFewShot {
            turns.append(("user", "INSTRUCTION: \(ex.instruction)\n\nTEXT:\n\(ex.text)"))
            turns.append(("assistant", ex.answer))
        }
        turns.append(("user", "INSTRUCTION: \(instruction.trimmingCharacters(in: .whitespacesAndNewlines))\n\nTEXT:\n\(selection)"))

        let raw = try await runWithFailover(
            system: system,
            messages: turns,
            maxTokens: 2048,
            anthropicKey: config.anthropicKey,
            anthropicModel: config.anthropicCommandModel,
            openAIKey: config.openAIKey,
            openAIModel: config.openAIFallbackCommandModel
        )
        let cleaned = TextPipeline.cleanCommandOutput(raw.text, fallback: selection)
        return PolishOutput(
            text: cleaned,
            model: raw.model,
            durationMS: raw.durationMS,
            usedFallbackProvider: raw.usedFallbackProvider,
            finishReason: raw.finishReason
        )
    }

    public func verifyAnthropicKey(apiKey: String, model: String = "claude-haiku-5-5") async throws {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw CloudError(code: "unauthorized", message: "Anthropic API key is empty.", retryable: false)
        }
        _ = try await callAnthropic(
            system: "Reply with OK.",
            messages: [("user", "ping")],
            maxTokens: 8,
            apiKey: key,
            model: model
        )
    }

    // MARK: - Provider Execution & Failover

    private func runWithFailover(
        system: String,
        messages: [(role: String, content: String)],
        maxTokens: Int,
        anthropicKey: String,
        anthropicModel: String,
        groqKey: String = "",
        openAIKey: String,
        openAIModel: String
    ) async throws -> PolishOutput {
        let ant = anthropicKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let grq = groqKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let oai = openAIKey.trimmingCharacters(in: .whitespacesAndNewlines)

        if !ant.isEmpty {
            do {
                return try await callAnthropic(
                    system: system,
                    messages: messages,
                    maxTokens: maxTokens,
                    apiKey: ant,
                    model: anthropicModel
                )
            } catch {
                if !grq.isEmpty {
                    if let groqOut = try? await callOpenAICompatible(
                        endpoint: groqChatURL,
                        provider: "Groq",
                        system: system,
                        messages: messages,
                        maxTokens: maxTokens,
                        apiKey: grq,
                        model: "llama-3.3-70b-versatile",
                        isFallback: true
                    ) {
                        return groqOut
                    }
                }
                if !oai.isEmpty {
                    return try await callOpenAICompatible(
                        endpoint: openAIChatURL,
                        provider: "OpenAI",
                        system: system,
                        messages: messages,
                        maxTokens: maxTokens,
                        apiKey: oai,
                        model: openAIModel,
                        isFallback: true
                    )
                }
                throw error
            }
        }

        if !grq.isEmpty {
            do {
                return try await callOpenAICompatible(
                    endpoint: groqChatURL,
                    provider: "Groq",
                    system: system,
                    messages: messages,
                    maxTokens: maxTokens,
                    apiKey: grq,
                    model: "llama-3.3-70b-versatile",
                    isFallback: false
                )
            } catch {
                if !oai.isEmpty {
                    return try await callOpenAICompatible(
                        endpoint: openAIChatURL,
                        provider: "OpenAI",
                        system: system,
                        messages: messages,
                        maxTokens: maxTokens,
                        apiKey: oai,
                        model: openAIModel,
                        isFallback: true
                    )
                }
                throw error
            }
        }

        guard !oai.isEmpty else {
            throw CloudError(code: "unauthorized", message: "No Anthropic, Groq, or OpenAI API key configured.", retryable: false)
        }
        return try await callOpenAICompatible(
            endpoint: openAIChatURL,
            provider: "OpenAI",
            system: system,
            messages: messages,
            maxTokens: maxTokens,
            apiKey: oai,
            model: openAIModel,
            isFallback: false
        )
    }

    private func callAnthropic(
        system: String,
        messages: [(role: String, content: String)],
        maxTokens: Int,
        apiKey: String,
        model: String
    ) async throws -> PolishOutput {
        struct Payload: Encodable {
            struct Msg: Encodable { let role: String; let content: String }
            let model: String
            let max_tokens: Int
            let temperature: Double
            let system: String
            let messages: [Msg]
        }
        let body = Payload(
            model: model,
            max_tokens: maxTokens,
            temperature: 0.0,
            system: system,
            messages: messages.map { .init(role: $0.role, content: $0.content) }
        )

        var request = URLRequest(url: anthropicURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 35
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)

        let started = Date()
        let resp: HTTPResponse
        do {
            resp = try await transport.send(request)
        } catch {
            throw CloudError(code: "network_unreachable", message: "Anthropic unreachable: \(error.localizedDescription)", retryable: true)
        }
        let elapsed = max(1, Int(Date().timeIntervalSince(started) * 1000))
        guard (200..<300).contains(resp.statusCode) else {
            throw mapHTTPError(status: resp.statusCode, data: resp.data, provider: "Anthropic")
        }

        struct Resp: Decodable {
            struct Block: Decodable { let type: String; let text: String? }
            let content: [Block]
            let stop_reason: String?
        }
        guard let decoded = try? JSONDecoder().decode(Resp.self, from: resp.data) else {
            throw CloudError(code: "invalid_response", message: "Unexpected Anthropic response.", retryable: true, httpStatus: resp.statusCode)
        }
        let combined = decoded.content.compactMap(\.text).joined()
        return PolishOutput(
            text: combined,
            model: model,
            durationMS: elapsed,
            usedFallbackProvider: false,
            finishReason: decoded.stop_reason
        )
    }

    private func callOpenAICompatible(
        endpoint: URL,
        provider: String,
        system: String,
        messages: [(role: String, content: String)],
        maxTokens: Int,
        apiKey: String,
        model: String,
        isFallback: Bool
    ) async throws -> PolishOutput {
        struct Payload: Encodable {
            struct Msg: Encodable { let role: String; let content: String }
            let model: String
            let max_tokens: Int
            let temperature: Double
            let messages: [Msg]
        }
        var chatMessages: [Payload.Msg] = [.init(role: "system", content: system)]
        chatMessages.append(contentsOf: messages.map { .init(role: $0.role, content: $0.content) })

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 35
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(
            Payload(model: model, max_tokens: maxTokens, temperature: 0.0, messages: chatMessages)
        )

        let started = Date()
        let resp: HTTPResponse
        do {
            resp = try await transport.send(request)
        } catch {
            throw CloudError(code: "network_unreachable", message: "\(provider) polish unreachable: \(error.localizedDescription)", retryable: true)
        }
        let elapsed = max(1, Int(Date().timeIntervalSince(started) * 1000))
        guard (200..<300).contains(resp.statusCode) else {
            throw mapHTTPError(status: resp.statusCode, data: resp.data, provider: provider)
        }

        struct Resp: Decodable {
            struct Choice: Decodable {
                struct Msg: Decodable { let content: String? }
                let message: Msg
                let finish_reason: String?
            }
            let choices: [Choice]
        }
        guard let decoded = try? JSONDecoder().decode(Resp.self, from: resp.data),
              let first = decoded.choices.first else {
            throw CloudError(code: "invalid_response", message: "Unexpected OpenAI polish response.", retryable: true, httpStatus: resp.statusCode)
        }
        return PolishOutput(
            text: first.message.content ?? "",
            model: isFallback ? "\(model) (failover)" : model,
            durationMS: elapsed,
            usedFallbackProvider: isFallback,
            finishReason: first.finish_reason
        )
    }

    private func buildDictationSystemPrompt(
        tone: ToneProfile?,
        vocabularyHint: String,
        context: FieldContext?
    ) -> String {
        var system = TextPipeline.dictationSystemPrompt
        if let tone, !tone.instructions.isEmpty {
            system += "\n- Style/Tone (\(tone.name)): \(tone.instructions)"
        }
        if !vocabularyHint.isEmpty {
            system += "\n- These spellings are already correct and must be kept exactly as written: \(vocabularyHint)."
        }
        if let context {
            var ctxLines: [String] = []
            if !context.appName.isEmpty { ctxLines.append("Active app: \(context.appName)") }
            if !context.windowTitle.isEmpty { ctxLines.append("Window: \(context.windowTitle)") }
            if !context.surroundingText.isEmpty {
                ctxLines.append("Nearby text for spelling/continuation reference ONLY (do NOT repeat or append it):\n\(context.surroundingText)")
            }
            if !ctxLines.isEmpty {
                system += "\n\n<reference_context>\n" + ctxLines.joined(separator: "\n") + "\n</reference_context>"
            }
        }
        return system
    }
}
