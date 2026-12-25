import Foundation

public struct HTTPResponse: Sendable {
    public let statusCode: Int
    public let data: Data
    /// How many seconds a busy service asked to be left alone, from its `retry-after` header.
    public let retryAfter: Double?

    public init(statusCode: Int, data: Data, retryAfter: Double? = nil) {
        self.statusCode = statusCode
        self.data = data
        self.retryAfter = retryAfter
    }
}

public protocol CloudHTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> HTTPResponse
    func prewarm(url: URL, headers: [String: String]) async
}

public extension CloudHTTPTransport {
    func prewarm(url: URL, headers: [String: String]) async {}
}

public struct URLSessionCloudTransport: CloudHTTPTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> HTTPResponse {
        let relayed = try FamilyRelay.turned(request)
        let (data, response) = try await session.data(for: relayed ?? request, delegate: relayed == nil ? nil : NoRedirects())
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        if relayed != nil, let refusal = FamilyRelay.refusal(http.statusCode) { throw refusal }
        return HTTPResponse(statusCode: http.statusCode, data: data, retryAfter: http.value(forHTTPHeaderField: "retry-after").flatMap(Double.init))
    }

    public func prewarm(url: URL, headers: [String: String]) async {
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 4
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        // Only the connection has to be open. The relay's own page for that needs no credential.
        if let family = FamilyRelay.connection(in: req) {
            req = URLRequest(url: URL(string: "https://\(family.host)/health")!, timeoutInterval: 4)
        }
        _ = try? await session.data(for: req)
    }
}
