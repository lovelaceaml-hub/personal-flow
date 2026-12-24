import Foundation
import os
import PersonalFlowContracts

/// Runs made-up dictations through every style with each writing service the app uses, and counts what came back.
/// Uses a throwaway database. `scripts/check-styles.sh` starts it.
struct StyleCheck: Decodable {
    /// Where the check stopped. Fixed text, so nothing a service answered is ever printed.
    enum Failure: Error, Equatable {
        case arguments, cases, reportExists, database, keys, configuration, report, notPassed
        case missing(style: String)
        case heldBack(style: String)
        case instruction(style: String)

        var line: String {
            switch self {
            case .arguments: "the start: it needs a file with cases and a place for the report. Nothing was sent."
            case .cases: "reading the file with cases. Nothing was sent."
            case .reportExists: "the report: that file is already there, and it may hold results. Choose another name. Nothing was sent."
            case .database: "making its own empty database. Nothing was sent."
            case .missing(let style): "the style \(style): this version does not have it. Nothing was sent."
            case .heldBack(let style): "the style \(style): it may not rewrite here. Nothing was sent."
            case .instruction(let style): "the style \(style): it does not carry the instruction it ships with. Nothing was sent."
            case .keys: "reading the saved keys without a password prompt. Nothing was sent."
            case .configuration: "the saved keys: none is for the writing service. Nothing was sent."
            case .report: "writing the report file."
            case .notPassed: "the result: not every style passed or was measured. The lines above and the report say which."
            }
        }
    }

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
            // "Three thirty" may come back as 3:30, so digits say nothing where numbers were spoken as words.
            let isSpelled = say.contains(/\b(?:one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|twenty|thirty|forty|fifty|sixty|hundred|thousand|first|second|third)\b/.ignoresCase())
            if !isSpelled { faults += digits(unnumbered).subtracting(digits(say)).sorted().map { "added: \($0)" } }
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
        /// The service that was asked, and the model that answered.
        let service: String
        let model: String?
    }

    struct Report: Codable {
        let planned: Int
        /// Every request sent, with the ones to a second service.
        let requests: Int
        /// The most this can have cost, at the dearest price below.
        let costAtMostUSD: Double
        let stoppedEarly: Bool
        /// The services in the order the app asks them.
        let services: [String]
        let outcomes: [Outcome]
        /// False in a report that was still being written when the check ended.
        var isFinished = true
    }

    /// One writing service on its own, so another one never answers in its place.
    struct Service {
        let name: String
        let config: CloudConfig

        static let groq = "Groq", anthropic = "Anthropic", openAI = "OpenAI"

        /// The two the app asks first. The third writes only when both fail.
        static func inUse(_ config: CloudConfig) -> [Service] {
            func only(_ keep: WritableKeyPath<CloudConfig, String>) -> CloudConfig {
                var one = config
                for key in [\CloudConfig.groqKey, \.anthropicKey, \.openAIKey] where key != keep { one[keyPath: key] = "" }
                return one
            }
            func has(_ key: String) -> Bool { !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            var all: [Service] = []
            if config.groqTurboEnabled, has(config.groqKey) { all.append(Service(name: groq, config: only(\.groqKey))) }
            if has(config.anthropicKey) { all.append(Service(name: anthropic, config: only(\.anthropicKey))) }
            if all.count < 2, has(config.openAIKey) { all.append(Service(name: openAI, config: only(\.openAIKey))) }
            return all
        }
    }

    /// Counts what is sent and what it costs, and refuses the rest.
    final class Limit: CloudHTTPTransport {
        /// US dollars a token. Groq's Qwen 3.8 27B is the dearest service the app writes with, and Haiku 5.5 costs an
        /// eighth of it. Read on December 23, 2026 at https://console.groq.com/docs/models and in Anthropic's price list.
        /// Anything else counts as the dearest.
        static let input = 0.80 / 1_000_000, output = 4.00 / 1_000_000
        static func share(_ request: URLRequest) -> Double { request.url?.host() == "api.anthropic.com" ? 0.125 : 1 }
        private let requests: Int
        private let cost: Double
        private let inner: any CloudHTTPTransport
        private let state = OSAllocatedUnfairLock(initialState: (sent: 0, cost: 0.0, isSpent: false, pause: 0.0))

        init(requests: Int = 1_500, cost: Double = 0.40, inner: any CloudHTTPTransport = URLSessionCloudTransport()) {
            self.requests = requests
            self.cost = cost
            self.inner = inner
        }

        var sent: Int { state.withLock { $0.sent } }
        var spent: Double { state.withLock { $0.cost } }
        var isSpent: Bool { state.withLock { $0.isSpent } }
        /// How many seconds the service that was too busy asked to be left alone, once.
        func takePause() -> Double { state.withLock { state in defer { state.pause = 0 }; return state.pause } }

        func send(_ request: URLRequest) async throws -> HTTPResponse {
            // Until the service says how many tokens it read, assume more than English text needs.
            let share = Self.share(request), price = Double(request.httpBody?.count ?? 0) / 3 * Self.input * share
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
            // Being turned away costs nothing.
            if response.statusCode == 429 {
                let pause = Self.pause(in: response.data)
                state.withLock { $0.cost -= price; $0.pause = pause }
                return response
            }
            let real = Self.price(of: response.data).map { $0 * share }
            state.withLock { $0.cost += real.map { $0 - price } ?? Double(response.data.count) / 3 * Self.output * share }
            return response
        }

        /// "Please try again in 1m7.5s." Without a time, half a minute.
        static func pause(in reply: Data) -> Double {
            let text = String(decoding: reply, as: UTF8.self)
            guard let match = text.firstMatch(of: /try again in (?:(\d+)h)?(?:(\d+)m(?!s))?(?:([\d.]+)(ms|s))?/.ignoresCase()) else { return 30 }
            let seconds = match.3.flatMap { Double($0) } ?? 0
            let total = (match.1.flatMap { Double($0) } ?? 0) * 3_600 + (match.2.flatMap { Double($0) } ?? 0) * 60 + (match.4 == "ms" ? seconds / 1_000 : seconds)
            return total > 0 ? total : 30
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

    /// A style that keeps the spoken words more often than this is not worth offering. One refusal never fails a style.
    static let mostRefused = 0.15
    /// Above this, and above one, too little was measured to judge a style.
    static let mostErrors = 0.1
    /// A service that is too busy is asked again this many times for one dictation, and never waited for longer than this.
    /// A longer wait means its allowance for the day is used up.
    static let mostTries = 8, longestPause = 180.0

    /// The styles that rewrite. Every case runs in each, with every service.
    let styles: [String]
    let cases: [Case]

    /// The whole check, from the file with cases to the report. `config` reads the keys, once everything else is right.
    static func run(
        cases: URL, report: URL, limit: Limit = Limit(), config: () throws -> CloudConfig, show: (String) -> Void = { print($0) }
    ) async throws {
        guard let data = try? Data(contentsOf: cases), let check = try? JSONDecoder().decode(StyleCheck.self, from: data),
              !check.styles.isEmpty, !check.cases.isEmpty else { throw Failure.cases }
        guard !FileManager.default.fileExists(atPath: report.path) else { throw Failure.reportExists }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        func save(_ results: Report) throws {
            do { try encoder.encode(results).write(to: report, options: .atomic) } catch { throw Failure.report }
        }
        let results = try await check.run(config: {
            let config = try config()
            guard config.hasPolishKey, !config.hasSyncConfig else { throw Failure.configuration }
            // Before the first request, so nothing is paid for that cannot be kept.
            let services = Service.inUse(config).map(\.name)
            try save(Report(planned: check.styles.count * check.cases.count * services.count, requests: 0, costAtMostUSD: 0, stoppedEarly: false,
                            services: services, outcomes: [], isFinished: false))
            return config
        }, limit: limit, progress: { try? save($0) }) // The last one below says if it failed.
        let summary = summary(results)
        summary.lines.forEach(show)
        try save(results)
        guard summary.passed else { throw Failure.notPassed }
    }

    /// Tries every style, also those that are not released: this is what decides whether they can be.
    /// Its database is made here, because one made before the styles are let through does not have them.
    /// `progress` gets everything measured so far after each result.
    func run(
        config: () throws -> CloudConfig, limit: Limit = Limit(), rest: (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        progress: (Report) -> Void = { _ in }
    ) async throws -> Report {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        return try await ToneProfile.$released.withValue(ToneProfile.rewriting) {
            guard let database = try? FlowDatabase(rootDirectory: root) else { throw Failure.database }
            try verifyStyles(in: database)
            return try await measure(database: database, services: Service.inUse(config()), limit: limit, rest: rest, progress: progress)
        }
    }

    /// Every style in the file is there, may rewrite, and is the one that ships. Otherwise the numbers would be about something else.
    func verifyStyles(in database: FlowDatabase) throws {
        let known = database.listTones()
        for id in styles {
            guard known.contains(where: { $0.id == id }), let shipped = ToneProfile.original(id: id),
                  // The same way a dictation finds it. Another style would come back for one that cannot be used.
                  let style = database.resolveTone(forBundleID: nil, overrideToneID: id), style.id == id else { throw Failure.missing(style: id) }
            guard [.reword, .reshape].contains(style.allowedFreedom), ToneProfile.rewriting.contains(id) else { throw Failure.heldBack(style: id) }
            guard style.instructions == shipped.instructions, style.name == shipped.name else { throw Failure.instruction(style: id) }
        }
    }

    private func measure(
        database: FlowDatabase, services: [Service], limit: Limit, rest: (Double) async throws -> Void, progress: (Report) -> Void
    ) async throws -> Report {
        let writers = services.map { ($0.name, DictationCoordinator(database: database, vault: KeychainVault(readOnly: $0.config), transport: limit)) }
        var outcomes: [Outcome] = []
        /// Services that asked for a longer pause than this check takes.
        var closed: Set<String> = []
        func soFar(isFinished: Bool = false) -> Report {
            Report(planned: styles.count * cases.count * services.count, requests: limit.sent, costAtMostUSD: (limit.spent * 1_000).rounded(.up) / 1_000,
                   stoppedEarly: limit.isSpent, services: services.map(\.name), outcomes: outcomes, isFinished: isFinished)
        }
        // One at a time, so each wait is what a single dictation would see. By case, so that stopping early
        // leaves every style and every service with about the same number of results.
        for sample in cases {
            for style in styles {
                for (service, coordinator) in writers where !limit.isSpent && !closed.contains(service) {
                    guard let outcome = try await measure(sample, style: style, service: service, coordinator: coordinator, database: database,
                                                          limit: limit, rest: rest, closed: &closed) else { continue }
                    outcomes.append(outcome)
                    progress(soFar())
                }
            }
        }
        return soFar(isFinished: true)
    }

    /// One dictation in one style with one service. Nil when the limit ended it.
    private func measure(
        _ sample: Case, style: String, service: String, coordinator: DictationCoordinator, database: FlowDatabase,
        limit: Limit, rest: (Double) async throws -> Void, closed: inout Set<String>
    ) async throws -> Outcome? {
        let item = HistoryItem(source: .macDictation, state: .delivered, rawText: sample.say, deliveredText: sample.say)
        func failed(_ reason: String, _ start: ContinuousClock.Instant) -> Outcome {
            Outcome(style: style, kind: sample.kind, said: sample.say, wrote: sample.say, verdict: .providerError, reason: reason,
                    faults: [], waitMS: Self.milliseconds(since: start), service: service, model: nil)
        }
        for attempt in 1... {
            let start = ContinuousClock.now
            let result: DictationPipelineResult
            do {
                try database.upsertHistory(item)
                result = try await coordinator.restyle(itemID: item.id, styleID: style)
            } catch {
                // One that failed says nothing about the others, and what was measured is paid for.
                return limit.isSpent ? nil : failed("failed", start)
            }
            let wait = Self.milliseconds(since: start)
            if limit.isSpent { return nil }
            // Too busy: wait as long as it asks and try the same one again, instead of measuring another service.
            if result.item.polishSkippedReason == "polish_rate_limited" {
                let pause = limit.takePause()
                if pause > Self.longestPause { closed.insert(service) }
                guard pause <= Self.longestPause, attempt < Self.mostTries else { return failed("too busy", start) }
                try await rest(pause + 1)
                continue
            }
            // Without an answer from a service there is nothing to judge.
            let isWritten = switch result.refusal {
            case .unavailable, .slow, .truncated, .empty: false
            case .some: true
            case nil: result.polished
            }
            // What the service wrote, also when the guard refused it, so a person can judge both.
            let wrote = isWritten ? result.item.polishedText : result.text
            let faults = isWritten ? sample.faults(in: wrote) : []
            let verdict: Verdict = !isWritten ? .providerError : result.refusal != nil ? .refused : faults.isEmpty ? .accepted : .wrong
            return Outcome(
                style: style, kind: sample.kind, said: sample.say, wrote: wrote, verdict: verdict,
                reason: result.refusal?.rawValue ?? (result.polished ? nil : "not sent"), faults: faults,
                waitMS: wait, service: service, model: isWritten ? result.item.polishModel : nil
            )
        }
        return nil
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        let wait = start.duration(to: .now).components
        return Int(wait.seconds * 1_000 + wait.attoseconds / 1_000_000_000_000_000)
    }

    /// One line for each style and one for each service in it, and whether all of them passed.
    /// The service the app asks first must have written at least half of what counts, or the style is not measured.
    static func summary(_ report: Report) -> (lines: [String], passed: Bool) {
        var order: [String] = []
        for outcome in report.outcomes where !order.contains(outcome.style) { order.append(outcome.style) }
        var passed = report.outcomes.count == report.planned && report.planned > 0
        func counts(_ rows: [Outcome]) -> String {
            func count(_ verdict: Verdict) -> Int { rows.filter { $0.verdict == verdict }.count }
            // Only waits for an answer say how long a style takes.
            let waits = rows.filter { $0.verdict != .providerError }.map(\.waitMS).sorted()
            let wait = waits.isEmpty ? "no wait measured"
                : "wait \(waits[waits.count / 2]) ms typical, \(waits[min(waits.count - 1, waits.count * 9 / 10)]) ms slow"
            return "\(rows.count) tried: \(count(.accepted)) accepted, \(count(.refused)) refused "
                + "(\(rows.count { $0.verdict == .refused && $0.faults.isEmpty }) with nothing found wrong), "
                + "\(count(.providerError)) service errors, \(count(.wrong)) accepted but wrong. \(wait)."
        }
        var lines: [String] = []
        for style in order {
            let rows = report.outcomes.filter { $0.style == style }
            func count(_ verdict: Verdict) -> Int { rows.filter { $0.verdict == verdict }.count }
            let answered = rows.count - count(.providerError)
            let first = rows.count { $0.service == report.services.first && $0.verdict != .providerError }
            let result = if count(.wrong) > 0 { "FAIL, a wrong rewrite got through" }
                else if answered == 0 || Double(count(.providerError)) > max(1, Double(rows.count) * mostErrors) { "NOT MEASURED, too many service errors" }
                else if first * 2 < answered { "NOT MEASURED, too few from \(report.services.first ?? "the first service")" }
                else if Double(count(.refused)) > max(1, Double(answered) * mostRefused) { "FAIL, refused too often" }
                else { "pass" }
            if result != "pass" { passed = false }
            lines.append("\(style): \(result). " + counts(rows))
            if report.services.count > 1 {
                for service in report.services {
                    let own = rows.filter { $0.service == service }
                    let models = Set(own.compactMap(\.model)).sorted().joined(separator: ", ")
                    lines.append("  \(service)\(models.isEmpty ? "" : " (\(models))"): " + counts(own))
                }
            }
        }
        lines.append("\(report.outcomes.count) of \(report.planned) tried, \(report.requests) requests, "
            + "at most \(String(format: "%.2f", report.costAtMostUSD)) USD.")
        if report.stoppedEarly { lines.append("Stopped at the limit.") }
        return (lines, passed)
    }
}
