import Foundation

public enum CommandOutcome: Sendable, Equatable {
    case success(CommandResponse)
    case failure(DictationError)
}

/// `POST /api/command`. Same transport, same never-throws shape and same stale-id rejection
/// as `DictateClient` — there is no path on which a caller could accidentally paste after a
/// failure.
///
/// The one deliberate difference is the timeout. A dictation is answered in about a second
/// warm and fifteen cold; a command runs the LONG-tier model over a whole selection, and
/// its worst case is a cold 4B load plus a long generation. Failing at 30 seconds would
/// abandon a rewrite that was seconds away, and unlike a dictation there is no fallback
/// text to show for it — so the client waits longer and the pill counts the seconds.
public struct CommandClient: Sendable {
    public let config: DictateClientConfig
    private let transport: any DictateTransport

    public init(
        config: DictateClientConfig,
        transport: any DictateTransport = URLSessionTransport()
    ) {
        self.config = config
        self.transport = transport
    }

    public func run(_ request: CommandRequest, audio: Data) async -> CommandOutcome {
        let boundary = MultipartBody.boundary()
        var urlRequest = URLRequest(url: config.commandURL)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue(
            MultipartBody.contentType(boundary: boundary), forHTTPHeaderField: "Content-Type"
        )
        urlRequest.httpBody = MultipartBody.encode(request, audio: audio, boundary: boundary)
        urlRequest.timeoutInterval = config.hardTimeout

        let sealed = urlRequest
        let transport = self.transport
        do {
            let (data, response) = try await withHardTimeout(seconds: config.hardTimeout) {
                try await transport.send(sealed)
            }
            return interpret(data: data, response: response, request: request)
        } catch is HardTimeout {
            return .failure(.hardTimeout(
                requestID: request.requestID, seconds: Int(config.hardTimeout)
            ))
        } catch {
            return .failure(DictateClient.mapTransportError(
                error, requestID: request.requestID, timeoutSeconds: Int(config.hardTimeout)
            ))
        }
    }

    /// Tell the daemon to stop, best effort.
    ///
    /// Abandoning the URLSession task only stops the Mac LISTENING. The daemon carries on,
    /// finishes the rewrite and marks it delivered — so history then showed a rewrite, as
    /// the thing that replaced his text, for a command he explicitly cancelled (found by
    /// review, 2026-08-06). There is an inherent race with a rewrite that is already
    /// finishing; the daemon only rewrites the state of a dictation that has not delivered,
    /// so losing the race is harmless.
    public func cancel(requestID: UUID) async {
        var urlRequest = URLRequest(
            url: config.baseURL.appendingPathComponent("api/dictations/\(requestID.uuidString)/cancel")
        )
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 5
        _ = try? await transport.send(urlRequest)
    }

    func interpret(
        data: Data, response: HTTPURLResponse, request: CommandRequest
    ) -> CommandOutcome {
        guard response.statusCode == 200 else {
            if let body = try? JSONDecoder().decode(APIErrorBody.self, from: data) {
                return .failure(DictationError(body.error, requestID: request.requestID))
            }
            return .failure(.malformedResponse(requestID: request.requestID))
        }
        guard let decoded = try? JSONDecoder().decode(CommandResponse.self, from: data) else {
            return .failure(.malformedResponse(requestID: request.requestID))
        }
        guard decoded.requestID == request.requestID else {
            return .failure(.staleResponse(requestID: request.requestID))
        }
        return .success(decoded)
    }
}

public extension DictateClientConfig {
    var commandURL: URL { baseURL.appendingPathComponent("api/command") }

    /// The command profile: same endpoint, a much longer patience. See `CommandClient`.
    static func command(baseURL: URL) -> DictateClientConfig {
        DictateClientConfig(baseURL: baseURL, hardTimeout: 90)
    }
}
