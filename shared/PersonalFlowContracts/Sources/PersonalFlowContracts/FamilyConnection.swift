import CryptoKit
import Foundation
import Security

/// The family phone has an independent Keychain item. It contains one revocable
/// relay capability, never the owner's provider credentials or sync configuration.
public struct FamilyConnection: Codable, Sendable, Equatable {
    let host: String
    let fingerprint: String
    let authorization: String

    public var isCloud: Bool { fingerprint == "webpki" }

    public enum PairError: Error { case invalid, failed, unavailable }

    static func parse(_ input: String) throws -> FamilyConnection {
        let pieces = input.split(separator: "|", omittingEmptySubsequences: false)
        guard input.utf8.count <= 256, !input.contains(where: { $0.isWhitespace }) else { throw PairError.invalid }
        if pieces.count == 3, pieces[0] == "pf-cloud-v1",
           pieces[1].range(of: #"^pf-voice-[a-f0-9]{12}\.[a-z0-9-]{1,63}\.workers\.dev$"#, options: .regularExpression) != nil,
           validHex(pieces[2]) {
            return FamilyConnection(host: String(pieces[1]), fingerprint: "webpki", authorization: String(pieces[2]))
        }
        guard pieces.count == 4, pieces[0] == "pf-family-v1",
              pieces[1].range(of: #"^[a-zA-Z0-9-]{1,63}\.local$"#, options: .regularExpression) != nil,
              !pieces[1].contains(where: { $0.isWhitespace }),
              validHex(pieces[2]), validHex(pieces[3]) else { throw PairError.invalid }
        return FamilyConnection(host: String(pieces[1]), fingerprint: String(pieces[2]),
                                authorization: String(pieces[3]))
    }

    static func validHex<S: StringProtocol>(_ input: S) -> Bool {
        input.utf8.count == 64 && input.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func route(_ remote: URL?) throws -> String {
        switch remote?.absoluteString {
        case "https://api.groq.com/openai/v1/audio/transcriptions": return "/audio/groq"
        case "https://api.openai.com/v1/audio/transcriptions": return "/audio/openai"
        case "https://api.groq.com/openai/v1/chat/completions": return "/text/groq"
        case "https://api.openai.com/v1/chat/completions": return "/text/openai"
        case "https://api.anthropic.com/v1/messages": return "/text/anthropic"
        default: throw PairError.invalid
        }
    }

    func request(_ path: String) throws -> URLRequest {
        let authority = isCloud ? host : "\(host):48453"
        guard let url = URL(string: "https://\(authority)\(path)") else { throw PairError.invalid }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(authorization)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 12
        return request
    }

    func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.allowsCellularAccess = true
        config.waitsForConnectivity = false
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config, delegate: FamilyTrust(host: host, pin: fingerprint), delegateQueue: nil)
    }

    public static func pair(_ input: String) async throws -> CloudConfig {
        let invitation = try parse(input)
        let session = invitation.session()
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: invitation.request("/pair"))
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let token = String(data: data, encoding: .utf8), validHex(token),
              token != invitation.authorization else { throw PairError.failed }
        var config = CloudConfig(openAIKey: "family", anthropicKey: "family",
                                 groqKey: "family", deepgramKey: "family")
        config.family = FamilyConnection(host: invitation.host, fingerprint: invitation.fingerprint,
                                         authorization: token)
        return config
    }

    public func check() async throws {
        let session = session()
        defer { session.finishTasksAndInvalidate() }
        let (_, response) = try await session.data(for: request("/check"))
        guard (response as? HTTPURLResponse)?.statusCode == 204 else { throw PairError.unavailable }
    }
}

private final class FamilyTrust: NSObject, URLSessionTaskDelegate {
    let host: String
    let pin: String
    init(host: String, pin: String) { self.host = host; self.pin = pin }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        if pin == "webpki", space.host == host, space.port == 443,
           space.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              space.host.lowercased() == host.lowercased(), space.port == 48453,
              let trust = space.serverTrust, let cert = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
              SHA256.hash(data: SecCertificateCopyData(cert) as Data).map({ String(format: "%02x", $0) }).joined() == pin,
              SecTrustSetAnchorCertificates(trust, [cert] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}

struct FamilyTransport: CloudHTTPTransport {
    let vault: KeychainVault
    func send(_ upstream: URLRequest) async throws -> HTTPResponse {
        guard let family = vault.loadConfig().family, upstream.httpMethod == "POST" else {
            throw FamilyConnection.PairError.unavailable
        }
        var request = try family.request(FamilyConnection.route(upstream.url))
        request.httpBody = upstream.httpBody
        request.timeoutInterval = family.isCloud ? min(25, upstream.timeoutInterval) : upstream.timeoutInterval
        request.setValue(upstream.value(forHTTPHeaderField: "Content-Type"), forHTTPHeaderField: "Content-Type")
        let session = family.session()
        defer { session.finishTasksAndInvalidate() }
        let result = try await URLSessionCloudTransport(session: session).send(request)
        if result.statusCode == 402 {
            throw CloudError(code: "budget", message: "Family limit reached. Enable offline dictation in Personal Flow.", retryable: false)
        }
        return result
    }
}

struct FamilySocketFactory: RealtimeWebSocketFactory {
    let connection: FamilyConnection
    func connect(request: URLRequest) -> any RealtimeWebSocketConnection {
        var url = URLComponents()
        url.scheme = "wss"
        url.host = connection.host
        url.port = connection.isCloud ? nil : 48453
        url.path = "/listen"
        url.queryItems = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?
            .filter { $0.name == "keyterm" }
        var local = URLRequest(url: url.url!)
        local.setValue("Bearer \(connection.authorization)", forHTTPHeaderField: "Authorization")
        local.timeoutInterval = 15
        let session = connection.session()
        let socket = URLSessionRealtimeWebSocketConnection(task: session.webSocketTask(with: local))
        session.finishTasksAndInvalidate()
        return socket
    }
}
