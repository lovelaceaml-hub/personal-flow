import Foundation

/// Whose iPhone this is. The code that is scanned decides it, and the app is the same for all.
public enum PhoneProfile: Sendable, Equatable {
    /// Nothing was scanned or typed in yet.
    case new
    /// The owner of the Mac: own provider keys, and the library in sync with the Mac.
    case owner
    /// Somebody in the family: a library that stays on this iPhone, and a connection that can be taken back.
    case family
}

/// What a scanned code sets up.
public enum PhoneSetup: Sendable {
    case owner(QRProvisioningPayload)
    /// An invitation, which works once.
    case family(FamilyConnection)

    /// The only place that decides which code an iPhone takes, so that no two libraries or accounts ever mix.
    public static func read(_ code: String, on config: CloudConfig, identity: AppIdentity = .current) throws -> PhoneSetup {
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        if let invitation = FamilyConnection(credential: code) {
            guard config.profile != .owner else { throw PhoneSetupError.isOwnersPhone }
            return .family(invitation)
        }
        guard let payload = try? QRProvisioningPayload.decode(from: code) else { throw PhoneSetupError.unknownCode }
        guard identity.isOwners, config.profile != .family else { throw PhoneSetupError.isFamilyPhone }
        return .owner(payload)
    }
}

public enum PhoneSetupError: Error, LocalizedError, Sendable, Equatable {
    case unknownCode, isOwnersPhone, isFamilyPhone, usedCode, unreachable

    public var errorDescription: String? {
        switch self {
        case .unknownCode: "This is not a Personal Flow code. Scan the one on the Mac."
        case .isOwnersPhone: "This iPhone has its own keys, so it can’t take a family code. Scan the setup code under iPhone in the Mac’s settings."
        case .isFamilyPhone: "That code is for the iPhone of the Mac’s owner. Scan the code under Family in the Mac’s settings."
        case .usedCode: "This code was used or is older than five minutes. Show a new one on the Mac."
        case .unreachable: "The family service can’t be reached. Check the connection and scan again."
        }
    }
}

/// How a family phone reaches the speech and writing services: through the owner's relay, with a credential for this one
/// phone that the owner can take back. It never holds a provider key.
public struct FamilyConnection: Codable, Sendable, Equatable {
    let host: String
    let authorization: String
    /// Version 3.1 told two kinds of connection apart by this.
    private let fingerprint: String

    private static let kind = "pf-cloud-v1"
    private static let internet = "webpki"

    init?(host: String, authorization: String) {
        guard host.wholeMatch(of: /pf-voice-[a-f0-9]{12}\.[a-z0-9\-]{1,63}\.workers\.dev/) != nil,
              authorization.wholeMatch(of: /[a-f0-9]{64}/) != nil else { return nil }
        (self.host, self.authorization, fingerprint) = (host, authorization, Self.internet)
    }

    /// The text of a family code. The same form stands in for the provider keys, see `FamilyRelay`.
    init?(credential: String) {
        let parts = credential.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == Self.kind else { return nil }
        self.init(host: String(parts[1]), authorization: String(parts[2]))
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard try c.decode(String.self, forKey: .fingerprint) == Self.internet,
              let saved = Self(host: try c.decode(String.self, forKey: .host), authorization: try c.decode(String.self, forKey: .authorization))
        else { throw PhoneSetupError.unknownCode }
        self = saved
    }

    var credential: String { [Self.kind, host, authorization].joined(separator: "|") }

    func request(_ path: String) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://\(host)\(path)")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("Bearer \(authorization)", forHTTPHeaderField: "Authorization")
        return request
    }

    /// Trades the invitation for this iPhone's own credential.
    public func pair() async throws -> FamilyConnection { try await pair(session: .shared) }

    func pair(session: URLSession) async throws -> FamilyConnection {
        guard let (data, response) = try? await session.data(for: request("/pair"), delegate: NoRedirects()) else { throw PhoneSetupError.unreachable }
        let status = (response as? HTTPURLResponse)?.statusCode
        guard status != 403 else { throw PhoneSetupError.usedCode }
        guard status == 200, let token = String(data: data, encoding: .utf8), token != authorization,
              let connection = Self(host: host, authorization: token) else { throw PhoneSetupError.unreachable }
        return connection
    }

    public enum Status: Sendable { case working, ended, unreachable }

    public func check() async -> Status {
        guard let (_, response) = try? await URLSession.shared.data(for: request("/check"), delegate: NoRedirects()) else { return .unreachable }
        return switch (response as? HTTPURLResponse)?.statusCode {
        case 204: .working
        case 403: .ended
        default: .unreachable
        }
    }
}

/// Sends a family phone's requests to the relay. Its credential stands where a provider key would, and every request that
/// carries it is turned here, just before it leaves. So the rest of the app needs no second path, and it reaches no provider.
enum FamilyRelay {
    static func connection(in request: URLRequest) -> FamilyConnection? {
        let key = request.value(forHTTPHeaderField: "x-api-key")
            ?? request.value(forHTTPHeaderField: "Authorization")?.split(separator: " ", maxSplits: 1).last.map(String.init)
        return key.flatMap(FamilyConnection.init(credential:))
    }

    /// The same request for the relay, or nil when it is not a family phone's.
    static func turned(_ request: URLRequest) throws -> URLRequest? {
        guard let family = connection(in: request) else { return nil }
        guard let path = path(for: request) else {
            throw CloudError(code: "bad_request", message: "The family service does not offer this.", retryable: false)
        }
        var turned = family.request(path)
        turned.httpMethod = request.httpMethod
        turned.httpBody = request.httpBody
        turned.timeoutInterval = request.timeoutInterval
        turned.allowsConstrainedNetworkAccess = request.allowsConstrainedNetworkAccess
        turned.setValue(request.value(forHTTPHeaderField: "Content-Type"), forHTTPHeaderField: "Content-Type")
        return turned
    }

    private static func path(for request: URLRequest) -> String? {
        guard let url = request.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        if url.scheme == "wss", url.host == "api.deepgram.com", url.path == "/v1/listen" {
            // The relay sets everything but the words to listen for.
            parts.queryItems = parts.queryItems?.filter { $0.name == "keyterm" }
            guard let words = parts.percentEncodedQuery, !words.isEmpty else { return "/listen" }
            return "/listen?" + words
        }
        guard request.httpMethod == "POST" else { return nil }
        parts.query = nil
        return switch parts.string {
        case "https://api.groq.com/openai/v1/audio/transcriptions": "/audio/groq"
        case "https://api.openai.com/v1/audio/transcriptions": "/audio/openai"
        case "https://api.deepgram.com/v1/listen": "/audio/deepgram"
        case "https://api.groq.com/openai/v1/chat/completions": "/text/groq"
        case "https://api.openai.com/v1/chat/completions": "/text/openai"
        case "https://api.anthropic.com/v1/messages": "/text/anthropic"
        default: nil
        }
    }

    /// What the relay itself refuses. The words are for the person, who has no key to check and no bill to pay.
    static func refusal(_ status: Int) -> CloudError? {
        switch status {
        case 401, 403: CloudError(code: "unauthorized", message: "This iPhone’s access has ended. Ask for a new family code.", retryable: false, httpStatus: status)
        case 402: CloudError(code: "billing", message: "This month’s limit is reached. Ask the owner of the Mac to raise it.", retryable: false, httpStatus: status)
        default: nil
        }
    }
}

final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}
