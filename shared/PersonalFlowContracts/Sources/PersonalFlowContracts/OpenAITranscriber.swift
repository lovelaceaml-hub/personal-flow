import Foundation

public struct CloudError: Error, LocalizedError, Sendable, Equatable {
    public let code: String
    public let message: String
    public let retryable: Bool
    public let httpStatus: Int?

    public init(code: String, message: String, retryable: Bool, httpStatus: Int? = nil) {
        self.code = code
        self.message = message
        self.retryable = retryable
        self.httpStatus = httpStatus
    }

    public var errorDescription: String? { message }
}

public struct TranscriptionResult: Sendable, Equatable {
    public let text: String
    public let model: String
    public let durationMS: Int
    /// Mean word confidence (0...1) when the provider reports one (Deepgram does). Logged, not yet a gate.
    public let confidence: Double?

    public init(text: String, model: String, durationMS: Int, confidence: Double? = nil) {
        self.text = text
        self.model = model
        self.durationMS = durationMS
        self.confidence = confidence
    }
}

public final class OpenAITranscriber: Sendable {
    private let transport: CloudHTTPTransport
    private let endpointURL = URL(string: "https://api.openai.com/v1/audio/transcriptions")!
    private let groqEndpointURL = URL(string: "https://api.groq.com/openai/v1/audio/transcriptions")!

    public init(transport: CloudHTTPTransport = URLSessionCloudTransport()) {
        self.transport = transport
    }

    public func transcribeWithConfig(
        audioURL: URL,
        config: CloudConfig,
        vocabularyHint: String = "",
        contextHint: String = ""
    ) async throws -> TranscriptionResult {
        if config.hasGroqKey && config.groqTurboEnabled {
            do {
                return try await transcribe(
                    audioURL: audioURL,
                    apiKey: config.groqKey,
                    model: "whisper-large-v3-turbo",
                    vocabularyHint: vocabularyHint,
                    contextHint: contextHint,
                    endpoint: groqEndpointURL,
                    providerName: "Groq"
                )
            } catch let err as CloudError where err.code == "no_speech" {
                throw err
            } catch {
                if config.hasASRKey {
                    return try await transcribe(
                        audioURL: audioURL,
                        apiKey: config.openAIKey,
                        model: config.openAIASRModel,
                        vocabularyHint: vocabularyHint,
                        contextHint: contextHint
                    )
                }
                throw error
            }
        }
        return try await transcribe(
            audioURL: audioURL,
            apiKey: config.openAIKey,
            model: config.openAIASRModel,
            vocabularyHint: vocabularyHint,
            contextHint: contextHint
        )
    }

    public func transcribe(
        audioURL: URL,
        apiKey: String,
        model: String = "gpt-4o-transcribe",
        vocabularyHint: String = "",
        contextHint: String = "",
        endpoint: URL? = nil,
        providerName: String = "OpenAI"
    ) async throws -> TranscriptionResult {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw CloudError(code: "unauthorized", message: "\(providerName) API key is not configured in Settings.", retryable: false)
        }

        let audioData: Data
        do {
            audioData = try Data(contentsOf: audioURL)
        } catch {
            throw CloudError(code: "audio_invalid", message: "Could not read audio file: \(error.localizedDescription)", retryable: false)
        }
        guard !audioData.isEmpty else {
            throw CloudError(code: "audio_invalid", message: "Recording was empty.", retryable: false)
        }

        var form = MultipartFormData()
        let filename = audioURL.lastPathComponent.isEmpty ? "recording.wav" : audioURL.lastPathComponent
        form.addFile(
            name: "file",
            filename: filename,
            mimeType: MultipartFormData.mimeType(for: filename),
            data: audioData
        )
        form.addField(name: "model", value: model)
        form.addField(name: "language", value: "en")
        form.addField(name: "response_format", value: "json")

        let promptText = buildPrompt(vocabularyHint: vocabularyHint, contextHint: contextHint)
        if !promptText.isEmpty {
            form.addField(name: "prompt", value: promptText)
        }

        var request = URLRequest(url: endpoint ?? endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = form.encoded()

        let started = Date()
        let response: HTTPResponse
        do {
            response = try await transport.send(request)
        } catch {
            throw CloudError(
                code: "network_unreachable",
                message: "Could not reach \(providerName) (\(error.localizedDescription)). Recording saved for retry.",
                retryable: true
            )
        }

        let elapsed = max(1, Int(Date().timeIntervalSince(started) * 1000))
        guard (200..<300).contains(response.statusCode) else {
            throw mapHTTPError(status: response.statusCode, data: response.data, provider: providerName)
        }

        struct Resp: Decodable { let text: String }
        guard let decoded = try? JSONDecoder().decode(Resp.self, from: response.data) else {
            throw CloudError(code: "invalid_response", message: "Unexpected response from \(providerName) transcription.", retryable: true, httpStatus: response.statusCode)
        }

        let text = decoded.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw CloudError(code: "no_speech", message: "No speech detected in recording.", retryable: false, httpStatus: response.statusCode)
        }
        return TranscriptionResult(text: text, model: model, durationMS: elapsed)
    }

    public func verifyKey(apiKey: String) async throws {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw CloudError(code: "unauthorized", message: "OpenAI API key is empty.", retryable: false)
        }
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/models")!)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let resp = try await transport.send(request)
        guard (200..<300).contains(resp.statusCode) else {
            throw mapHTTPError(status: resp.statusCode, data: resp.data, provider: "OpenAI")
        }
    }

    private func buildPrompt(vocabularyHint: String, contextHint: String) -> String {
        var parts: [String] = []
        if !vocabularyHint.isEmpty {
            parts.append("Terms & spellings: \(vocabularyHint)")
        }
        if !contextHint.isEmpty {
            parts.append("Context: \(String(contextHint.prefix(350)))")
        }
        return String(parts.joined(separator: "\n").prefix(800))
    }
}

func mapHTTPError(status: Int, data: Data, provider: String) -> CloudError {
    struct ErrEnvelope: Decodable {
        struct Inner: Decodable { let message: String? }
        let error: Inner?
    }
    let detail = (try? JSONDecoder().decode(ErrEnvelope.self, from: data))?.error?.message
    let suffix = detail.map { ": \($0)" } ?? ""

    switch status {
    case 401, 403:
        return CloudError(code: "unauthorized", message: "\(provider) rejected the API key\(suffix)", retryable: false, httpStatus: status)
    case 429:
        return CloudError(code: "rate_limited", message: "\(provider) rate limit reached\(suffix)", retryable: true, httpStatus: status)
    case 400...499:
        return CloudError(code: "bad_request", message: "\(provider) refused request (HTTP \(status))\(suffix)", retryable: false, httpStatus: status)
    default:
        return CloudError(code: "provider_unavailable", message: "\(provider) temporary error (HTTP \(status))\(suffix)", retryable: true, httpStatus: status)
    }
}
