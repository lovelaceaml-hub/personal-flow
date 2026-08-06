import Foundation
import PersonalFlowContracts

/// The one place in the iPhone product that speaks HTTP.
///
/// Everything it does obeys the frozen rule from `docs/CONTRACTS.md`: *any* non-200,
/// malformed body, or client timeout means an error state and NEVER an insert. It is the
/// container app's job alone — the keyboard extension links neither this file nor the
/// package's network path, because "Keyboard extension never loads ML, never owns network
/// retries" (PLAN.md, Phase 3).

// MARK: - Transport

/// Injected so the whole request/response/error surface is testable with `swift test` on
/// the Mac — no simulator, no live daemon, no network.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            // No cookies, no credential storage, no shared cache: a dictation request has
            // nothing worth persisting and a cached 401 would be a confusing bug.
            configuration.httpCookieAcceptPolicy = .never
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.waitsForConnectivity = false
            self.session = URLSession(configuration: configuration)
        }
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw DictateError.invalidResponse("The reply was not an HTTP response.")
        }
        return (data, http)
    }
}

// MARK: - Client

public struct DictateClient: Sendable {

    private let credentials: DeviceCredentials
    private let transport: HTTPTransport

    public init(credentials: DeviceCredentials, transport: HTTPTransport = URLSessionTransport()) {
        self.credentials = credentials
        self.transport = transport
    }

    /// How long to wait before giving up, matching the phone page's policy: the daemon is
    /// asked to wait for the polish (`polish_deadline_ms = 0`), so a slow answer is normal
    /// — but "normal" has to end somewhere, or a wedged daemon means a spinner forever.
    public static func timeout(forAudioSeconds seconds: Double) -> TimeInterval {
        max(30, seconds) + 120
    }

    // MARK: Pairing

    public func pair(code: String, deviceName: String) async throws -> PairingClaimResponse {
        var request = URLRequest(url: credentials.endpoint.pairingClaimURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(
            PairingClaimRequest(code: code, deviceName: deviceName)
        )
        let (data, http) = try await perform(request)
        try check(http, data: data, requestID: nil)
        do {
            return try JSONDecoder().decode(PairingClaimResponse.self, from: data)
        } catch {
            throw DictateError.invalidResponse("The pairing reply was not in the expected shape.")
        }
    }

    // MARK: Dictation

    /// Sends one recording and returns what to insert. `audio` is read from the spool by
    /// the caller, which is what guarantees it was on disk before this was ever called.
    public func dictate(
        _ spooled: SpooledDictation,
        audio: Data,
        audioSeconds: Double
    ) async throws -> DictateResponse {
        guard let token = credentials.token else { throw DictateError.notPaired }

        let form = spooled.request.multipart(audio: audio)
        var request = URLRequest(url: credentials.endpoint.dictateURL)
        request.httpMethod = "POST"
        request.timeoutInterval = Self.timeout(forAudioSeconds: audioSeconds)
        request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
        // Header, never a URL parameter — a URL ends up in logs, in history, in a screen
        // recording. docs/CONTRACTS.md: "Tokens NEVER appear in URLs or logs."
        request.setValue(token, forHTTPHeaderField: "X-Device-Token")
        request.httpBody = form.encoded()

        let (data, http) = try await perform(request)
        try check(http, data: data, requestID: spooled.request.requestID)
        do {
            return try JSONDecoder().decode(DictateResponse.self, from: data)
        } catch {
            // A 200 whose body will not parse. The taxonomy has a code for exactly this,
            // and it is client-generated only.
            throw DictateError.invalidResponse("The Mac's answer was not in the expected shape.")
        }
    }

    /// Whether the Mac is reachable at all. Used to decide between the normal path and the
    /// on-device fallback, and to know when a spooled recording is worth retrying.
    ///
    /// It asks `/api/history/last`, because that route needs the token: a 200 or a 404
    /// both prove the daemon is up AND that this device is still authorised, while a 401
    /// tells us the pairing has been revoked — which no amount of retrying will fix.
    public func reachability() async -> Reachability {
        guard let token = credentials.token else { return .notPaired }
        var request = URLRequest(url: credentials.endpoint.lastDictationURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 6
        request.setValue(token, forHTTPHeaderField: "X-Device-Token")
        do {
            let (_, http) = try await perform(request)
            switch http.statusCode {
            case 401: return .unauthorized
            case 200, 404: return .reachable
            default: return .unreachable
            }
        } catch {
            return .unreachable
        }
    }

    public enum Reachability: Sendable, Equatable {
        case reachable
        case unreachable
        case unauthorized
        case notPaired

        public var canUpload: Bool { self == .reachable }
    }

    // MARK: Plumbing

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            return try await transport.send(request)
        } catch let error as DictateError {
            throw error
        } catch let error as URLError {
            switch error.code {
            case .timedOut: throw DictateError.timedOut
            case .cancelled: throw DictateError(code: "cancelled", message: "Cancelled.", retryable: true)
            default: throw DictateError.unreachable(error.localizedDescription)
            }
        } catch {
            throw DictateError.unreachable(error.localizedDescription)
        }
    }

    private func check(_ http: HTTPURLResponse, data: Data, requestID: UUID?) throws {
        guard http.statusCode != 200 else { return }
        // The daemon answers every failure in the frozen error shape. When it does, show
        // exactly what it said — its message already names the user action.
        if let body = try? JSONDecoder().decode(APIErrorBody.self, from: data) {
            throw DictateError.fromBody(body, httpStatus: http.statusCode)
        }
        // No parseable body: something between here and the daemon answered instead (a
        // proxy, a captive portal). Say that rather than inventing a daemon error code.
        if http.statusCode == 401 { throw DictateError.notPaired }
        throw DictateError(
            code: "daemon_unreachable",
            message: "The Mac answered with HTTP \(http.statusCode) and no explanation.",
            retryable: http.statusCode >= 500,
            userAction: "Check that Personal Flow is running on the Mac.",
            httpStatus: http.statusCode
        )
    }
}
