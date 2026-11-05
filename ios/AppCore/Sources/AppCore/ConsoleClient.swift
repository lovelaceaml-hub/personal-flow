import Foundation
import PersonalFlowContracts

/// The container app's read/write access to what the Mac already knows.
///
/// Phase 3B turned the app from a launcher into a console. Everything those tabs show is
/// already served by the daemon — `/api/history`, `/api/vocabulary`, `/api/snippets`, all
/// gated by the same device token `/api/dictate` uses — so this is a client, not new
/// backend. `daemon/` was not touched in this phase.
///
/// Deliberately separate from `DictateClient`: that one lives in `KeyboardCore` because the
/// keyboard extension needs it, and a keyboard has no business holding code for browsing
/// history.
public struct ConsoleClient: Sendable {

    private let credentials: DeviceCredentials
    private let transport: HTTPTransport

    public init(credentials: DeviceCredentials, transport: HTTPTransport = URLSessionTransport()) {
        self.credentials = credentials
        self.transport = transport
    }

    // MARK: - Types

    /// One row of `/api/history`. Only the fields the app shows are decoded — the daemon
    /// sends the whole `dictations` row and additive columns must not break an older phone.
    public struct HistoryItem: Codable, Sendable, Equatable, Identifiable {
        public let id: Int
        public let requestID: String
        public let source: String
        public let state: String
        public let deliveredText: String?
        public let deliveredPolished: Bool
        public let errorCode: String?
        public let createdAt: Double

        public var date: Date { Date(timeIntervalSince1970: createdAt) }
        /// What to show. A dictation that failed has no text, and saying so beats a blank row.
        public var displayText: String { deliveredText ?? "" }
        public var failed: Bool { deliveredText == nil }

        enum CodingKeys: String, CodingKey {
            case id
            case requestID = "request_id"
            case source, state
            case deliveredText = "delivered_text"
            case deliveredPolished = "delivered_polished"
            case errorCode = "error_code"
            case createdAt = "created_at"
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(Int.self, forKey: .id)
            requestID = try container.decode(String.self, forKey: .requestID)
            source = try container.decode(String.self, forKey: .source)
            state = try container.decode(String.self, forKey: .state)
            deliveredText = try container.decodeIfPresent(String.self, forKey: .deliveredText)
            // SQLite stores this as an INTEGER, so it arrives as 0/1 rather than a JSON bool.
            deliveredPolished = ((try? container.decode(Int.self, forKey: .deliveredPolished)) ?? 0) != 0
                || ((try? container.decode(Bool.self, forKey: .deliveredPolished)) ?? false)
            errorCode = try container.decodeIfPresent(String.self, forKey: .errorCode)
            createdAt = try container.decode(Double.self, forKey: .createdAt)
        }
    }

    public struct VocabularyItem: Codable, Sendable, Equatable, Identifiable {
        public let id: Int
        public let wrong: String
        public let correct: String
        public let profileID: String

        enum CodingKeys: String, CodingKey {
            case id, wrong, correct
            case profileID = "profile_id"
        }
    }

    public struct SnippetItem: Codable, Sendable, Equatable, Identifiable {
        public let id: Int
        public let triggerPhrase: String
        public let expansion: String
        public let profileID: String

        enum CodingKeys: String, CodingKey {
            case id
            case triggerPhrase = "trigger_phrase"
            case expansion
            case profileID = "profile_id"
        }
    }

    private struct Items<Item: Codable & Sendable>: Codable, Sendable {
        let items: [Item]
    }

    // MARK: - Reads

    public func history(limit: Int = 100) async throws -> [HistoryItem] {
        // `query:`, not a `?` inside the path — `appendingPathComponent` would escape it to
        // `%3F` and every load of the Home tab would 404. (Found by the Phase 3B review.)
        try await get(Items<HistoryItem>.self, path: "api/history", query: ["limit": String(limit)]).items
    }

    public func vocabulary() async throws -> [VocabularyItem] {
        try await get(Items<VocabularyItem>.self, path: "api/vocabulary").items
    }

    public func snippets() async throws -> [SnippetItem] {
        try await get(Items<SnippetItem>.self, path: "api/snippets").items
    }

    // MARK: - Writes

    public func addVocabulary(wrong: String, correct: String) async throws {
        try await send(path: "api/vocabulary", method: "POST",
                       body: ["wrong": wrong, "correct": correct])
    }

    public func deleteVocabulary(id: Int) async throws {
        try await send(path: "api/vocabulary/\(id)", method: "DELETE", body: nil)
    }

    public func addSnippet(trigger: String, expansion: String) async throws {
        try await send(path: "api/snippets", method: "POST",
                       body: ["trigger_phrase": trigger, "expansion": expansion])
    }

    public func deleteSnippet(id: Int) async throws {
        try await send(path: "api/snippets/\(id)", method: "DELETE", body: nil)
    }

    public func deleteHistory(id: Int) async throws {
        try await send(path: "api/history/\(id)", method: "DELETE", body: nil)
    }

    /// "It misheard this — fix it", from a history row. Takes the dictation's own profile
    /// on the Mac's side, so a correction learned from church dictation lands in the church
    /// profile instead of leaking across the work boundary.
    public func quickLearn(historyID: Int, wrong: String, correct: String) async throws {
        try await send(path: "api/vocabulary/quick-learn", method: "POST",
                       body: ["history_id": historyID, "wrong": wrong, "correct": correct])
    }

    // MARK: - Plumbing

    private func request(path: String, method: String, query: [String: String] = [:]) throws -> URLRequest {
        guard let token = credentials.token else { throw DictateError.notPaired }
        var request = URLRequest(url: credentials.endpoint.url(path: path, query: query))
        request.httpMethod = method
        request.timeoutInterval = 20
        // Header, never a URL parameter. docs/CONTRACTS.md: "Tokens NEVER appear in URLs".
        request.setValue(token, forHTTPHeaderField: "X-Device-Token")
        return request
    }

    private func get<T: Decodable>(_ type: T.Type, path: String, query: [String: String] = [:]) async throws -> T {
        let (data, http) = try await perform(try request(path: path, method: "GET", query: query))
        try check(http, data: data)
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw DictateError.invalidResponse("The Mac's answer was not in the expected shape.")
        }
    }

    private func send(path: String, method: String, body: [String: Any]?) async throws {
        var request = try request(path: path, method: method)
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, http) = try await perform(request)
        try check(http, data: data)
    }

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            return try await transport.send(request)
        } catch let error as DictateError {
            throw error
        } catch let error as URLError where error.code == .timedOut {
            throw DictateError.timedOut
        } catch {
            throw DictateError.unreachable(error.localizedDescription)
        }
    }

    private func check(_ http: HTTPURLResponse, data: Data) throws {
        guard http.statusCode != 200 else { return }
        if let body = try? JSONDecoder().decode(APIErrorBody.self, from: data) {
            throw DictateError.fromBody(body, httpStatus: http.statusCode)
        }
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
