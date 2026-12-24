import Foundation
import os
import PersonalFlowContracts

/// Runs made-up dictations through Automatic with the service that writes it, and keeps what came back for somebody to read.
/// Dictation shares that service's allowance for the day, so this stays small, slow and well below it.
/// `scripts/check-cleanup.sh` starts it. Its database is a throwaway one.
struct CleanupCheck: Decodable {
    /// Made-up dictations, as the recognizer writes them.
    let texts: [String]

    /// Dictation needs the rest of the day's requests, and of each minute's.
    static let mostRequests = 40, leftForDictation = 40, pause = 40.0

    struct Outcome: Codable {
        let said, wrote, delivered: String
        /// Why nothing was sent, or why the answer was not used.
        let reason: String?
        let model: String?
        let serviceMS: Int
    }

    struct Report: Codable {
        var app = StyleCheck.app
        var outcomes: [Outcome] = []
        var requests = 0
        /// What the service said is left of the day's requests.
        var leftToday: Int?
        var isFinished = false
    }

    /// Asks Groq only, counts, and stops before dictation would notice.
    final class Limit: CloudHTTPTransport {
        private let most: Int
        private let state = OSAllocatedUnfairLock(initialState: (sent: 0, left: Int?.none, isClosed: false))
        init(most: Int) { self.most = most }

        var sent: Int { state.withLock { $0.sent } }
        var left: Int? { state.withLock { $0.left } }
        var isClosed: Bool { state.withLock { $0.isClosed } }

        func send(_ request: URLRequest) async throws -> HTTPResponse {
            let mayGo = state.withLock { state in
                guard request.url?.host() == "api.groq.com", !state.isClosed, state.sent < most, (state.left ?? .max) > CleanupCheck.leftForDictation else {
                    state.isClosed = true
                    return false
                }
                state.sent += 1
                return true
            }
            guard mayGo else { throw CloudError(code: "limit", message: "The check reached its limit.", retryable: false) }
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            let left = http.value(forHTTPHeaderField: "x-ratelimit-remaining-requests").flatMap(Int.init)
            // Turned away means that dictation is turned away too, so it never asks again.
            state.withLock { $0.left = left ?? $0.left; $0.isClosed = $0.isClosed || http.statusCode != 200 }
            return HTTPResponse(statusCode: http.statusCode, data: data)
        }
    }

    static func run(cases: URL, report: URL, config: () throws -> CloudConfig) async throws {
        guard let data = try? Data(contentsOf: cases), let check = try? JSONDecoder().decode(Self.self, from: data),
              (1...mostRequests).contains(check.texts.count) else { throw StyleCheck.Failure.cases }
        guard !FileManager.default.fileExists(atPath: report.path) else { throw StyleCheck.Failure.reportExists }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        guard let database = try? FlowDatabase(rootDirectory: root) else { throw StyleCheck.Failure.database }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var results = Report()
        func save() throws {
            do { try encoder.encode(results).write(to: report, options: .atomic) } catch { throw StyleCheck.Failure.report }
        }
        try save()
        let config = try config()
        guard config.hasGroqKey else { throw StyleCheck.Failure.configuration }
        let limit = Limit(most: check.texts.count)
        // No other key is even there.
        let groq = CloudConfig(openAIKey: "", anthropicKey: "", groqKey: config.groqKey, groqTurboEnabled: true)
        let writer = DictationCoordinator(database: database, vault: KeychainVault(readOnly: groq), transport: limit)
        for text in check.texts where !limit.isClosed {
            let before = limit.sent
            let item = HistoryItem(source: .macDictation, state: .delivered, rawText: text, deliveredText: text)
            try database.upsertHistory(item)
            let result = try await writer.restyle(itemID: item.id, styleID: ToneProfile.automaticID)
            results.outcomes.append(Outcome(said: text, wrote: result.item.polishedText, delivered: result.text, reason: result.item.polishSkippedReason,
                                            model: result.item.polishModel, serviceMS: result.item.polishMS))
            (results.requests, results.leftToday) = (limit.sent, limit.left)
            try save()
            if limit.sent > before, results.outcomes.count < check.texts.count { try await Task.sleep(for: .seconds(pause)) }
        }
        results.isFinished = !limit.isClosed
        try save()
        print("\(results.outcomes.count) of \(check.texts.count) dictations, \(results.requests) requests, \(results.leftToday.map(String.init) ?? "an unknown number") left today")
    }
}
