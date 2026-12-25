import Foundation
import os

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

    public init(text: String, model: String, durationMS: Int) {
        self.text = text
        self.model = model
        self.durationMS = durationMS
    }
}

final class OpenAITranscriber: Sendable {
    private let transport: CloudHTTPTransport
    private let endpointURL = URL(string: "https://api.openai.com/v1/audio/transcriptions")!
    private let groqEndpointURL = URL(string: "https://api.groq.com/openai/v1/audio/transcriptions")!
    /// Services that went silent, and until when the others are asked before them.
    private let silent = OSAllocatedUnfairLock(initialState: [String: Date]())
    private static let silentPause: TimeInterval = 300

    init(transport: CloudHTTPTransport = URLSessionCloudTransport()) {
        self.transport = transport
    }

    /// Sends the saved file to each configured service in turn until one answers.
    /// No prompt is sent: a prompted transcriber can write the prompt back as speech.
    ///
    /// A service that has another behind it may be silent for `silence` seconds, or for its share of the time until
    /// `deadline` when that is shorter. Sending the file does not count as silence, so a slow connection is not cut off.
    func transcribeWithConfig(
        audioURL: URL, config: CloudConfig, silence: TimeInterval = 30, deadline: ContinuousClock.Instant? = nil
    ) async throws -> TranscriptionResult {
        var attempts: [(name: String, send: (TimeInterval) async throws -> TranscriptionResult)] = []
        if config.hasGroqKey && config.groqTurboEnabled {
            attempts.append(("Groq", {
                try await self.transcribe(audioURL: audioURL, apiKey: config.groqKey, model: "whisper-large-v3-turbo",
                                          endpoint: self.groqEndpointURL, providerName: "Groq", silence: $0)
            }))
        }
        if config.hasASRKey || !config.hasDeepgramKey && attempts.isEmpty {
            attempts.append(("OpenAI", {
                try await self.transcribe(audioURL: audioURL, apiKey: config.openAIKey, model: config.openAIASRModel, silence: $0)
            }))
        }
        if config.hasDeepgramKey {
            attempts.append(("Deepgram", { try await self.transcribeWithDeepgram(audioURL: audioURL, apiKey: config.deepgramKey, silence: $0) }))
        }
        // One that went silent a moment ago is still asked, but last, so not every recording waits for it.
        let paused = silent.withLock { $0.filter { $0.value > Date() } }
        attempts = attempts.filter { paused[$0.name] == nil } + attempts.filter { paused[$0.name] != nil }

        var failure: CloudError?, last: CloudError?
        /// The first one that was given up on so that others could be asked.
        var hurried: (wait: TimeInterval, send: (TimeInterval) async throws -> TranscriptionResult)?
        for (index, attempt) in attempts.enumerated() {
            let left = attempts.count - index
            var wait = Self.longestSilence
            if left > 1 {
                wait = silence
                if let deadline { wait = min(wait, max(5, Double((deadline - .now).components.seconds) / Double(left))) }
            }
            do {
                return try await attempt.send(wait)
            } catch let error as CloudError {
                // The file itself is the problem, so another service would say the same.
                if ["no_speech", "audio_invalid"].contains(error.code) { throw error }
                last = error
                if left > 1, hurried == nil, error.code == "network_unreachable" { hurried = (wait, attempt.send) }
                // Report the failure that a later retry could still get past.
                if failure == nil || (failure?.retryable == false && error.retryable) { failure = error }
            }
        }
        // The others can be reached and do not help, a wrong key for example. So the slow one gets the rest of the time.
        if let hurried, last?.code != "network_unreachable" {
            let left = deadline.map { ($0 - .now) / .seconds(1) } ?? Self.longestSilence
            // The same time again would end the same way.
            if left >= hurried.wait * 1.5 { return try await hurried.send(min(left, Self.longestSilence)) }
        }
        throw failure ?? CloudError(code: "unauthorized", message: "No speech service is set up in Settings.", retryable: false)
    }

    /// For the last service, which nobody waits behind.
    private static let longestSilence: TimeInterval = 90

    private func transcribeWithDeepgram(audioURL: URL, apiKey: String, silence: TimeInterval) async throws -> TranscriptionResult {
        let audio = try readAudio(audioURL)
        var components = URLComponents(string: "https://api.deepgram.com/v1/listen")!
        components.queryItems = [
            URLQueryItem(name: "model", value: "nova-3"),
            URLQueryItem(name: "smart_format", value: "true"),
            URLQueryItem(name: "punctuate", value: "true"),
            URLQueryItem(name: "mip_opt_out", value: "true"),
        ]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.timeoutInterval = silence
        request.setValue("Token \(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        request.setValue(MultipartFormData.mimeType(for: audioURL.lastPathComponent), forHTTPHeaderField: "Content-Type")
        request.httpBody = audio
        let (response, elapsed) = try await send(request, providerName: "Deepgram")
        struct Resp: Decodable {
            struct Results: Decodable { let channels: [Channel] }
            struct Channel: Decodable { let alternatives: [Alternative] }
            struct Alternative: Decodable { let transcript: String }
            let results: Results
        }
        guard let decoded = try? JSONDecoder().decode(Resp.self, from: response.data),
              let best = decoded.results.channels.first?.alternatives.first else {
            throw Self.unexpected("Deepgram", response)
        }
        return try Self.result(best.transcript, model: "nova-3", elapsed: elapsed)
    }

    private func readAudio(_ url: URL) throws -> Data {
        let data: Data
        do { data = try Data(contentsOf: url) } catch {
            throw CloudError(code: "audio_invalid", message: "This recording could not be read.", retryable: false)
        }
        guard !data.isEmpty else {
            throw CloudError(code: "audio_invalid", message: "This recording is empty.", retryable: false)
        }
        return data
    }

    private func send(_ request: URLRequest, providerName: String) async throws -> (HTTPResponse, Int) {
        let started = Date()
        let response: HTTPResponse
        do {
            response = try await transport.send(request)
            try Task.checkCancellation()
        } catch {
            try Task.checkCancellation()
            if error is CancellationError || error is CloudError { throw error }
            if error.isTimeout { silent.withLock { $0[providerName] = Date().addingTimeInterval(Self.silentPause) } }
            throw CloudError(
                code: "network_unreachable",
                message: "Could not reach \(providerName). The recording is saved, so you can retry.",
                retryable: true
            )
        }
        guard (200..<300).contains(response.statusCode) else {
            throw mapHTTPError(status: response.statusCode, data: response.data, provider: providerName)
        }
        return (response, max(1, Int(Date().timeIntervalSince(started) * 1000)))
    }

    private static func unexpected(_ provider: String, _ response: HTTPResponse) -> CloudError {
        CloudError(code: "invalid_response", message: "\(provider) sent an answer that could not be read.",
                   retryable: true, httpStatus: response.statusCode)
    }

    private static func result(_ text: String, model: String, elapsed: Int) throws -> TranscriptionResult {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw CloudError(code: "no_speech", message: "No speech was heard in this recording.", retryable: false)
        }
        return TranscriptionResult(text: text, model: model, durationMS: elapsed)
    }

    func transcribe(
        audioURL: URL,
        apiKey: String,
        model: String,
        endpoint: URL? = nil,
        providerName: String = "OpenAI",
        silence: TimeInterval = 90
    ) async throws -> TranscriptionResult {
        try Task.checkCancellation()
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw CloudError(code: "unauthorized", message: "Add your \(providerName) key in Settings.", retryable: false)
        }

        let audioData = try readAudio(audioURL)
        var form = MultipartFormData()
        let filename = audioURL.lastPathComponent.isEmpty ? "recording.wav" : audioURL.lastPathComponent
        form.addFile(
            name: "file",
            filename: filename,
            mimeType: MultipartFormData.mimeType(for: filename),
            data: audioData
        )
        form.addField(name: "model", value: model)
        if model == "gpt-transcribe" {
            form.addField(name: "languages[]", value: "en")
        } else {
            form.addField(name: "language", value: "en")
            form.addField(name: "response_format", value: "json")
        }

        var request = URLRequest(url: endpoint ?? endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = silence
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = form.encoded()

        let (response, elapsed) = try await send(request, providerName: providerName)
        struct Resp: Decodable { let text: String }
        guard let decoded = try? JSONDecoder().decode(Resp.self, from: response.data) else {
            throw Self.unexpected(providerName, response)
        }
        return try Self.result(decoded.text, model: model, elapsed: elapsed)
    }
}

extension Error {
    /// URLSession gave up because nothing moved for the request's `timeoutInterval`.
    var isTimeout: Bool {
        let error = self as NSError
        return error.domain == NSURLErrorDomain && error.code == NSURLErrorTimedOut
    }
}

/// Used for transcription, cleanup and selected text, so the words must be true for all of them.
func mapHTTPError(status: Int, data: Data, provider: String) -> CloudError {
    struct ErrEnvelope: Decodable {
        struct Inner: Decodable { let message: String? }
        let error: Inner?
    }
    let detail = (try? JSONDecoder().decode(ErrEnvelope.self, from: data))?.error?.message
    let suffix = detail.map { ": \($0)" } ?? "."

    switch status {
    case 401, 403:
        return CloudError(code: "unauthorized", message: "\(provider) did not accept the key. Check it in Settings.", retryable: false, httpStatus: status)
    case 402:
        return CloudError(code: "billing", message: "\(provider) needs a payment or more credit.", retryable: false, httpStatus: status)
    case 408:
        return CloudError(code: "provider_unavailable", message: "\(provider) took too long.", retryable: true, httpStatus: status)
    case 413:
        return CloudError(code: "too_large", message: "This is too long for \(provider).", retryable: false, httpStatus: status)
    case 429:
        return CloudError(code: "rate_limited", message: "\(provider) is busy. Try again in a minute\(suffix)", retryable: true, httpStatus: status)
    case 400...499:
        return CloudError(code: "bad_request", message: "\(provider) did not accept this request (\(status))\(suffix)", retryable: false, httpStatus: status)
    default:
        return CloudError(code: "provider_unavailable", message: "\(provider) is having trouble (\(status)). Try again later.", retryable: true, httpStatus: status)
    }
}
