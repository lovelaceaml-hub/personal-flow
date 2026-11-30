import Foundation

public struct HTTPResponse: Sendable {
    public let statusCode: Int
    public let headers: [String: String]
    public let data: Data

    public init(statusCode: Int, headers: [String: String] = [:], data: Data) {
        self.statusCode = statusCode
        self.headers = headers
        self.data = data
    }

    public func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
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
        var headerMap: [String: String] = [:]
        for (k, v) in http.allHeaderFields {
            if let ks = k as? String, let vs = v as? String {
                headerMap[ks] = vs
            }
        }
        return HTTPResponse(statusCode: http.statusCode, headers: headerMap, data: data)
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
