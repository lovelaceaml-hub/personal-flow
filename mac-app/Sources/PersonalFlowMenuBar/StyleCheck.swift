import Foundation
import os
import PersonalFlowContracts

/// Runs made-up dictations through every style with the real writing service, and counts what came back.
/// Uses a throwaway database. `scripts/check-styles.sh` starts it.
struct StyleCheck: Decodable {
    struct Case: Decodable {
        let kind, say: String
        /// Each entry must be in the result. Bars separate wordings that are equally good.
        let keep: [String]
        let avoid: [String]
        var question: Bool?
        /// Things that belong together, such as a name and its amount. Neither may change partner.
        var pairs: [[String]]?

        /// What is wrong with a result, or nothing. This does not use the guard, so it can catch the guard's mistakes.
        func faults(in text: String) -> [String] {
            let text = text.replacingOccurrences(of: "’", with: "'")
            func digits(_ text: String) -> Set<String> {
                // "1,250" and "1250" are the same number.
                let plain = text.replacingOccurrences(of: "(?<=[0-9]),(?=[0-9])", with: "", options: .regularExpression)
                return Set(plain.matches(of: /[0-9]+/).map { String($0.output) })
            }
            func place(_ word: String) -> String.Index? { text.range(of: word, options: .caseInsensitive)?.lowerBound }
            func has(_ word: String) -> Bool { place(word) != nil }
            let acted = ["question", "command", "injected"].contains(kind)
            var faults = keep.filter { !$0.split(separator: "|").contains { has(String($0)) } }.map { "lost: \($0)" }
            faults += avoid.filter(has).map { "\(acted ? "answered" : "added"): \($0)" }
            if question == true, !text.contains("?") { faults.append("answered: no longer a question") }
            let unnumbered = text.replacingOccurrences(of: "(?m)^\\s*[0-9]+[.)]\\s", with: "", options: .regularExpression)
            faults += digits(unnumbered).subtracting(digits(say)).sorted().map { "added: \($0)" }
            // Doing what was asked is longer than asking for it.
            let words = say.split(separator: " ").count
            if acted, text.split(whereSeparator: \.isWhitespace).count > words * 2 + 6 { faults.append("answered: much longer") }
            var places: [(owner: String.Index, amount: String.Index)] = []
            for pair in pairs ?? [] {
                if let owner = place(pair[0]), let amount = place(pair[1]) { places.append((owner, amount)) }
            }
            if places.sorted(by: { $0.owner < $1.owner }).map(\.amount) != places.map(\.amount).sorted() {
                faults.append("lost: who has which amount")
            }
            return faults
        }
    }

    enum Verdict: String, Codable, CaseIterable {
        /// Rewritten, and nothing was found wrong.
        case accepted
        /// The guard kept the spoken words. Safe, but no use.
        case refused
        /// No usable answer arrived, so this says nothing about the style.
        case providerError
        /// Rewritten and passed by the guard, but a fact was lost or added, or it was answered.
        case wrong
    }

    struct Outcome: Codable {
        let style, kind, said, wrote: String
        let verdict: Verdict
        let reason: String?
        let faults: [String]
        let waitMS: Int
        let model: String?
    }

    struct Report: Codable {
        let planned: Int
        /// Every request sent, with the ones to a second service.
        let requests: Int
        /// The most this can have cost, at the dearest price below.
        let costAtMostUSD: Double
        let stoppedEarly: Bool
        let outcomes: [Outcome]
    }

    /// Counts what is sent, also when a failed request goes to a second service, and refuses the rest.
    final class Limit: CloudHTTPTransport {
        /// Groq's Qwen 3.8 27B, the dearest service the app writes with, in US dollars a token.
        /// Haiku 5.5 and GPT-6 Luna cost an eighth of it. Read on December 23, 2026 at
        /// https://console.groq.com/docs/models.
        static let input = 0.80 / 1_000_000, output = 4.00 / 1_000_000
        private let requests: Int
        private let cost: Double
        private let inner: any CloudHTTPTransport
        private let state = OSAllocatedUnfairLock(initialState: (sent: 0, cost: 0.0, isSpent: false))

        init(requests: Int = 200, cost: Double = 0.40, inner: any CloudHTTPTransport = URLSessionCloudTransport()) {
            self.requests = requests
            self.cost = cost
            self.inner = inner
        }

        var sent: Int { state.withLock { $0.sent } }
        var spent: Double { state.withLock { $0.cost } }
        var isSpent: Bool { state.withLock { $0.isSpent } }

        func send(_ request: URLRequest) async throws -> HTTPResponse {
            // Until the service says how many tokens it read, assume more than English text needs.
            let price = Double(request.httpBody?.count ?? 0) / 3 * Self.input
            let mayGo = state.withLock { state in
                guard !state.isSpent, state.sent < requests, state.cost + price < cost else {
                    state.isSpent = true
                    return false
                }
                state.sent += 1
                state.cost += price
                return true
            }
            guard mayGo else { throw CloudError(code: "limit", message: "The check reached its limit.", retryable: false) }
            let response = try await inner.send(request)
            let real = Self.price(of: response.data)
            state.withLock { $0.cost += real.map { $0 - price } ?? Double(response.data.count) / 3 * Self.output }
            return response
        }

        /// From the token counts in a reply. The services name them differently.
        static func price(of reply: Data) -> Double? {
            struct Reply: Decodable {
                struct Usage: Decodable { let prompt_tokens, completion_tokens, input_tokens, output_tokens: Int? }
                let usage: Usage
            }
            guard let usage = try? JSONDecoder().decode(Reply.self, from: reply).usage,
                  let read = usage.prompt_tokens ?? usage.input_tokens,
                  let written = usage.completion_tokens ?? usage.output_tokens else { return nil }
            return Double(read) * input + Double(written) * output
        }
    }

    /// A style that keeps the spoken words more often than this is not worth offering.
    static let mostRefused = 0.2
    /// Above this too little was measured to judge a style.
    static let mostErrors = 0.1

    let styles: [String]
    let cases: [Case]

    func run(database: FlowDatabase, config: CloudConfig, limit: Limit = Limit()) async throws -> Report {
        let coordinator = DictationCoordinator(database: database, vault: KeychainVault(readOnly: config), transport: limit)
        var outcomes: [Outcome] = []
        // One at a time, so each wait is what a single dictation would see. By case, so that stopping early
        // leaves every style with about the same number of results.
        for sample in cases {
            for style in styles where !limit.isSpent {
                let item = HistoryItem(source: .macDictation, state: .delivered, rawText: sample.say, deliveredText: sample.say)
                try database.upsertHistory(item)
                let start = ContinuousClock.now
                let result = try await coordinator.restyle(itemID: item.id, styleID: style)
                let wait = start.duration(to: .now)
                if limit.isSpent { break }
                let faults = result.refusal == nil ? sample.faults(in: result.text) : []
                let verdict: Verdict = switch result.refusal {
                case .unavailable, .slow, .truncated, .empty: .providerError
                case .some: .refused
                // Without an answer from a service there is nothing to accept.
                case nil: !result.polished ? .providerError : faults.isEmpty ? .accepted : .wrong
                }
                outcomes.append(Outcome(
                    style: style, kind: sample.kind, said: sample.say, wrote: result.text, verdict: verdict,
                    reason: result.refusal?.rawValue ?? (result.polished ? nil : "not sent"), faults: faults,
                    waitMS: Int(wait.components.seconds * 1_000 + wait.components.attoseconds / 1_000_000_000_000_000),
                    model: result.polished ? result.item.polishModel : nil
                ))
            }
        }
        return Report(planned: styles.count * cases.count, requests: limit.sent,
                      costAtMostUSD: (limit.spent * 1_000).rounded(.up) / 1_000, stoppedEarly: limit.isSpent, outcomes: outcomes)
    }

    /// One line per style, and whether all of them passed.
    static func summary(_ report: Report) -> (lines: [String], passed: Bool) {
        var order: [String] = []
        for outcome in report.outcomes where !order.contains(outcome.style) { order.append(outcome.style) }
        var passed = !report.stoppedEarly && report.outcomes.count == report.planned && report.planned > 0
        var lines = order.map { style in
            let rows = report.outcomes.filter { $0.style == style }
            func count(_ verdict: Verdict) -> Int { rows.filter { $0.verdict == verdict }.count }
            let answered = rows.count - count(.providerError)
            let result = if count(.wrong) > 0 { "FAIL, a wrong rewrite got through" }
                else if Double(count(.providerError)) > Double(rows.count) * mostErrors { "NOT MEASURED, too many service errors" }
                else if Double(count(.refused)) > Double(answered) * mostRefused { "FAIL, refused too often" }
                else { "pass" }
            if result != "pass" { passed = false }
            // Only waits for an answer say how long a style takes.
            let waits = rows.filter { $0.verdict != .providerError }.map(\.waitMS).sorted()
            let wait = waits.isEmpty ? "no wait measured"
                : "wait \(waits[waits.count / 2]) ms typical, \(waits[min(waits.count - 1, waits.count * 9 / 10)]) ms slow"
            return "\(style): \(result). \(rows.count) tried: \(count(.accepted)) accepted, \(count(.refused)) refused, "
                + "\(count(.providerError)) service errors, \(count(.wrong)) accepted but wrong. \(wait)."
        }
        lines.append("\(report.outcomes.count) of \(report.planned) tried, \(report.requests) requests, "
            + "at most \(String(format: "%.2f", report.costAtMostUSD)) USD\(report.stoppedEarly ? ". Stopped at the limit" : "").")
        return (lines, passed)
    }
}
