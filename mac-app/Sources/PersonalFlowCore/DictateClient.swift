import Foundation

/// The one thing the client does with the network, behind a protocol so every failure path
/// — refused connection, hang, garbage body, wrong id — is unit-testable with no daemon
/// running. Phase 1's Track A daemon may not even exist while this is being built, and
/// `daemon_unreachable` has to be a first-class state either way.
public protocol DictateTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct DictateClientConfig: Sendable, Equatable {
    /// Loopback only. The daemon binds 127.0.0.1:8825 under launchd; nothing else may.
    public var baseURL: URL
    /// HARD client timeout. When it expires the app shows an error and NEVER pastes; the
    /// wav is already on disk, so Retry works.
    public var hardTimeout: TimeInterval

    public init(
        baseURL: URL = URL(string: "http://127.0.0.1:8825")!,
        hardTimeout: TimeInterval = 30
    ) {
        self.baseURL = baseURL
        self.hardTimeout = hardTimeout
    }

    public static let `default` = DictateClientConfig()

    public var dictateURL: URL { baseURL.appendingPathComponent("api/dictate") }
    /// The history page the menu opens.
    public var historyURL: URL { baseURL }
}

/// Never throws. Every outcome is either a response the app may paste, or an error it must
/// show — there is no third path where a caller could accidentally paste on failure.
public enum DictateOutcome: Sendable, Equatable {
    case success(DictateResponse)
    case failure(DictationError)
}

public struct DictateClient: Sendable {
    public let config: DictateClientConfig
    private let transport: any DictateTransport

    public init(config: DictateClientConfig = .default, transport: any DictateTransport = URLSessionTransport()) {
        self.config = config
        self.transport = transport
    }

    /// - Parameter audio: bytes read from the wav that was closed BEFORE this call.
    public func dictate(_ request: DictateRequest, audio: Data) async -> DictateOutcome {
        let boundary = MultipartBody.boundary()
        var urlRequest = URLRequest(url: config.dictateURL)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue(MultipartBody.contentType(boundary: boundary), forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = MultipartBody.encode(request, audio: audio, boundary: boundary)
        // Belt and braces: URLSession's own timeout as well as the hard race below, because
        // a stubbed transport has no URLSession behind it.
        urlRequest.timeoutInterval = config.hardTimeout

        let sealed = urlRequest
        let transport = self.transport
        do {
            let (data, response) = try await withHardTimeout(seconds: config.hardTimeout) {
                try await transport.send(sealed)
            }
            return interpret(data: data, response: response, request: request)
        } catch is HardTimeout {
            return .failure(.hardTimeout(requestID: request.requestID, seconds: Int(config.hardTimeout)))
        } catch {
            return .failure(Self.mapTransportError(
                error, requestID: request.requestID, timeoutSeconds: Int(config.hardTimeout)
            ))
        }
    }

    func interpret(data: Data, response: HTTPURLResponse, request: DictateRequest) -> DictateOutcome {
        guard response.statusCode == 200 else {
            if let body = try? JSONDecoder().decode(APIErrorBody.self, from: data) {
                return .failure(DictationError(body.error, requestID: request.requestID))
            }
            // A non-200 whose body we cannot read is still a failure, never a paste.
            return .failure(.malformedResponse(requestID: request.requestID))
        }
        guard let decoded = try? JSONDecoder().decode(DictateResponse.self, from: data) else {
            return .failure(.malformedResponse(requestID: request.requestID))
        }
        guard decoded.requestID == request.requestID else {
            // Stale-result rejection at the wire level, before the state machine ever sees it.
            return .failure(.staleResponse(requestID: request.requestID))
        }
        return .success(decoded)
    }

    static func mapTransportError(_ error: any Error, requestID: UUID, timeoutSeconds: Int) -> DictationError {
        guard let urlError = error as? URLError else {
            return .daemonUnreachable(requestID: requestID)
        }
        switch urlError.code {
        case .timedOut:
            return .hardTimeout(requestID: requestID, seconds: timeoutSeconds)
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
            return DictationError(
                code: .networkUnreachable,
                message: "The connection to the dictation service dropped.",
                requestID: requestID,
                retryable: true,
                userAction: "Your recording was saved. Use Retry from the menu."
            )
        default:
            // cannotConnectToHost / cannotFindHost / everything else on loopback means the
            // daemon is not answering — which is the honest thing to say.
            return .daemonUnreachable(requestID: requestID)
        }
    }
}

// MARK: - Hard timeout

struct HardTimeout: Error {}

/// Races the work against a sleep. A transport that never returns must not leave Anthony
/// staring at a spinning menu-bar icon forever.
func withHardTimeout<T: Sendable>(
    seconds: TimeInterval,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            throw HardTimeout()
        }
        defer { group.cancelAll() }
        guard let first = try await group.next() else { throw HardTimeout() }
        return first
    }
}

// MARK: - Real transport

public struct URLSessionTransport: DictateTransport {
    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            // Loopback traffic must never be routed through a proxy or cached.
            configuration.connectionProxyDictionary = [:]
            configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            configuration.waitsForConnectivity = false
            self.session = URLSession(configuration: configuration)
        }
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }
}
