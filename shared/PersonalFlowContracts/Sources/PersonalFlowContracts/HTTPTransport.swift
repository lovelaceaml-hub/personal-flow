import Foundation

public struct HTTPResponse: Sendable {
    public let statusCode: Int
    public let data: Data

    public init(statusCode: Int, data: Data) {
        self.statusCode = statusCode
        self.data = data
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
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return HTTPResponse(statusCode: http.statusCode, data: data)
    }

    public func prewarm(url: URL, headers: [String: String]) async {
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 4
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        _ = try? await session.data(for: req)
    }
}
