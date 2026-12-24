import Foundation
import os
import PersonalFlowContracts

/// Runs made-up dictations through every style with the real writing service, and counts what came back.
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

    /// A rewrite whose answer is known, to measure the second opinion on more than what this run happens to write.
    struct Pair: Codable {
        let style, said, wrote: String
        /// What changed. Nothing in a faithful one.
        let wrong: String?
    }

    /// The same service, asked whether the meaning changed. Only measured here: no dictation waits for it.
    struct Opinion: Codable {
        let saysChanged: Bool
        let waitMS: Int
    }

    struct PairOutcome: Codable {
        let pair: Pair
        let opinion: Opinion?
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
        /// Nil when no answer came.
        var opinion: Opinion?
    }

    struct Report: Codable {
        let planned: Int
        /// Every request sent, with the ones to a second service.
        let requests: Int
        /// The most this can have cost, at the dearest price below.
        let costAtMostUSD: Double
        let stoppedEarly: Bool
        let outcomes: [Outcome]
        var pairs: [PairOutcome] = []
        /// False in a report that was still being written when the check ended.
        var isFinished = true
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

    /// A style that keeps the spoken words more often than this is not worth offering. One refusal never fails a style.
    static let mostRefused = 0.2
    /// Above this, and above one, too little was measured to judge a style.
    static let mostErrors = 0.1

    /// The styles that rewrite. Every case runs in each, with a second opinion.
    let styles: [String]
    let cases: [Case]
    var pairs: [Pair] = []

    /// Dictations written in a style. The second opinions and the pairs come on top.
    var planned: Int { styles.count * cases.count }
    var plannedRequests: Int { planned * 2 + pairs.count }

    /// The whole check, from the file with cases to the report. `config` reads the keys, once everything else is right.
    static func run(
        cases: URL, report: URL, limit: Limit = Limit(), config: () throws -> CloudConfig, show: (String) -> Void = { print($0) }
    ) async throws {
        guard let data = try? Data(contentsOf: cases), let check = try? JSONDecoder().decode(StyleCheck.self, from: data),
              check.planned > 0 else { throw Failure.cases }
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
            try save(Report(planned: check.planned, requests: 0, costAtMostUSD: 0, stoppedEarly: false, outcomes: [], isFinished: false))
            return config
        }, limit: limit) { try? save($0) } // The last one below says if it failed.
        let summary = summary(results)
        summary.lines.forEach(show)
        try save(results)
        guard summary.passed else { throw Failure.notPassed }
    }

    /// Tries every style, also those that are not released: this is what decides whether they can be.
    /// Its database is made here, because one made before the styles are let through does not have them.
    /// `progress` gets everything measured so far after each result.
    func run(config: () throws -> CloudConfig, limit: Limit = Limit(), progress: (Report) -> Void = { _ in }) async throws -> Report {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        return try await ToneProfile.$released.withValue(ToneProfile.rewriting) {
            guard let database = try? FlowDatabase(rootDirectory: root) else { throw Failure.database }
            try verifyStyles(in: database)
            return try await measure(database: database, config: config(), limit: limit, progress: progress)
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
        database: FlowDatabase, config: CloudConfig, limit: Limit, progress: (Report) -> Void
    ) async throws -> Report {
        let coordinator = DictationCoordinator(database: database, vault: KeychainVault(readOnly: config), transport: limit)
        func ask(_ said: String, _ wrote: String) async -> Opinion? {
            guard !limit.isSpent else { return nil }
            let start = ContinuousClock.now
            guard let changed = try? await coordinator.secondOpinion(said: said, wrote: wrote) else { return nil }
            return Opinion(saysChanged: changed, waitMS: Self.milliseconds(since: start))
        }
        var outcomes: [Outcome] = []
        var judged: [PairOutcome] = []
        func soFar(isFinished: Bool = false) -> Report {
            Report(planned: planned, requests: limit.sent, costAtMostUSD: (limit.spent * 1_000).rounded(.up) / 1_000,
                   stoppedEarly: limit.isSpent, outcomes: outcomes, pairs: judged, isFinished: isFinished)
        }
        // One at a time, so each wait is what a single dictation would see. By case, so that stopping early
        // leaves every style with about the same number of results.
        for sample in cases {
            for style in styles where !limit.isSpent {
                let item = HistoryItem(source: .macDictation, state: .delivered, rawText: sample.say, deliveredText: sample.say)
                let start = ContinuousClock.now
                let result: DictationPipelineResult
                do {
                    try database.upsertHistory(item)
                    result = try await coordinator.restyle(itemID: item.id, styleID: style)
                } catch {
                    if limit.isSpent { break }
                    // One that failed says nothing about the others, and what was measured is paid for.
                    outcomes.append(Outcome(style: style, kind: sample.kind, said: sample.say, wrote: sample.say, verdict: .providerError,
                                            reason: "failed", faults: [], waitMS: Self.milliseconds(since: start), model: nil))
                    progress(soFar())
                    continue
                }
                let wait = Self.milliseconds(since: start)
                if limit.isSpent { break }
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
                outcomes.append(Outcome(
                    style: style, kind: sample.kind, said: sample.say, wrote: wrote, verdict: verdict,
                    reason: result.refusal?.rawValue ?? (result.polished ? nil : "not sent"), faults: faults,
                    waitMS: wait, model: isWritten ? result.item.polishModel : nil,
                    opinion: nil
                ))
                // The rewrite is kept before its second opinion is asked for.
                progress(soFar())
                if isWritten {
                    outcomes[outcomes.count - 1].opinion = await ask(sample.say, wrote)
                    progress(soFar())
                }
            }
        }
        for pair in pairs where !limit.isSpent {
            judged.append(PairOutcome(pair: pair, opinion: await ask(pair.said, pair.wrote)))
            progress(soFar())
        }
        return soFar(isFinished: true)
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        let wait = start.duration(to: .now).components
        return Int(wait.seconds * 1_000 + wait.attoseconds / 1_000_000_000_000_000)
    }

    /// How often the second opinion would have helped or got in the way. It never changes whether a style passes.
    private static func opinionLines(_ report: Report) -> [String] {
        func flagged(_ opinions: [Opinion?]) -> String {
            let answers = opinions.compactMap { $0 }
            return "\(answers.count { $0.saysChanged }) of \(answers.count)"
        }
        func written(_ verdict: Verdict) -> [Opinion?] { report.outcomes.filter { $0.verdict == verdict }.map(\.opinion) }
        let waits = (report.outcomes.map(\.opinion) + report.pairs.map(\.opinion)).compactMap { $0?.waitMS }.sorted()
        guard !waits.isEmpty else { return [] }
        return ["Second opinion, on this run: objected to \(flagged(written(.wrong))) wrong rewrites the guard let through, "
                    + "\(flagged(written(.accepted))) accepted ones and \(flagged(written(.refused))) the guard refused.",
                "Second opinion, on the pairs: objected to \(flagged(report.pairs.filter { $0.pair.wrong != nil }.map(\.opinion))) wrong ones and "
                    + "\(flagged(report.pairs.filter { $0.pair.wrong == nil }.map(\.opinion))) faithful ones. "
                    + "Added wait \(waits[waits.count / 2]) ms typical, \(waits[min(waits.count - 1, waits.count * 9 / 10)]) ms slow."]
    }

    /// One line per style, and whether all of them passed. Reaching the limit during the pairs, which come last, takes nothing from that.
    static func summary(_ report: Report) -> (lines: [String], passed: Bool) {
        var order: [String] = []
        for outcome in report.outcomes where !order.contains(outcome.style) { order.append(outcome.style) }
        var passed = report.outcomes.count == report.planned && report.planned > 0
        var lines = order.map { style in
            let rows = report.outcomes.filter { $0.style == style }
            func count(_ verdict: Verdict) -> Int { rows.filter { $0.verdict == verdict }.count }
            let answered = rows.count - count(.providerError)
            let result = if count(.wrong) > 0 { "FAIL, a wrong rewrite got through" }
                else if answered == 0 || Double(count(.providerError)) > max(1, Double(rows.count) * mostErrors) { "NOT MEASURED, too many service errors" }
                else if Double(count(.refused)) > max(1, Double(answered) * mostRefused) { "FAIL, refused too often" }
                else { "pass" }
            if result != "pass" { passed = false }
            // Only waits for an answer say how long a style takes.
            let waits = rows.filter { $0.verdict != .providerError }.map(\.waitMS).sorted()
            let wait = waits.isEmpty ? "no wait measured"
                : "wait \(waits[waits.count / 2]) ms typical, \(waits[min(waits.count - 1, waits.count * 9 / 10)]) ms slow"
            return "\(style): \(result). \(rows.count) tried: \(count(.accepted)) accepted, \(count(.refused)) refused "
                + "(\(rows.count { $0.verdict == .refused && $0.faults.isEmpty }) with nothing found wrong), "
                + "\(count(.providerError)) service errors, \(count(.wrong)) accepted but wrong. \(wait). "
                + "The second opinion objected to \(rows.count { $0.opinion?.saysChanged == true })."
        }
        lines += opinionLines(report)
        lines.append("\(report.outcomes.count) of \(report.planned) tried, \(report.requests) requests, "
            + "at most \(String(format: "%.2f", report.costAtMostUSD)) USD.")
        if report.stoppedEarly { lines.append("Stopped at the limit, with \(report.pairs.count { $0.opinion != nil }) pairs answered.") }
        return (lines, passed)
    }
}
