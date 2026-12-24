import Foundation
import os
import PersonalFlowContracts

/// Where a check stopped, in fixed text, so nothing a service answered is ever printed.
protocol CheckFailure: Error { var line: String { get } }

/// Runs made-up dictations through every style that rewrites, and counts what came back. Only Claude writes those
/// styles, so only Claude is asked, and the allowance that dictation needs from another service is left alone.
/// Uses a throwaway database. `scripts/check-styles.sh` starts it.
struct StyleCheck: Decodable {
    /// US dollars a token, from Anthropic's price list. Claude can keep the beginning of a request: `keeping` is the price to store it
    /// for five minutes and `kept` the price to use it again.
    struct Prices {
        let input, output, keeping, kept: Double
        init(input: Double, output: Double, keeping: Double, kept: Double) {
            (self.input, self.output, self.keeping, self.kept) = (input / 1_000_000, output / 1_000_000, keeping / 1_000_000, kept / 1_000_000)
        }
        /// Claude Haiku 5.5, read on December 24, 2026.
        static let haiku = Prices(input: 0.10, output: 0.50, keeping: 0.125, kept: 0.01)
        /// Claude Sonnet 5.6, read on December 24, 2026.
        static let sonnet = Prices(input: 2, output: 10, keeping: 2.5, kept: 0.10)
    }

    /// Where the check stopped. Fixed text, so nothing a service answered is ever printed.
    enum Failure: CheckFailure, Equatable {
        case arguments, cases, reportExists, database, keys, configuration, report, notPassed
        case missing(style: String)
        case heldBack(style: String)
        case instruction(style: String)
        case flawed(cases: [Int])
        case tooFew(String)

        var line: String {
            switch self {
            case .arguments: "the start: it needs a file with cases and a place for the report. Nothing was sent."
            case .cases: "reading the file with cases. Nothing was sent."
            case .reportExists: "the report: that file is already there, and it may hold results. Choose another name. Nothing was sent."
            case .database: "making its own empty database. Nothing was sent."
            case .missing(let style): "the style \(style): this version does not have it. Nothing was sent."
            case .heldBack(let style): "the style \(style): it may not rewrite here. Nothing was sent."
            case .instruction(let style): "the style \(style): it does not carry the instruction it ships with. Nothing was sent."
            case .flawed(let cases): "the file with cases: the spoken words of number \(cases.map(String.init).joined(separator: ", ")) do not pass their own keep and avoid. Nothing was sent."
            case .tooFew(let what): "the file with cases: \(what). Nothing was sent, so the new sentences are not used up."
            case .keys: "reading the saved keys without a password prompt. Nothing was sent."
            case .configuration: "the saved keys: none is for Anthropic, which writes these styles. Nothing was sent."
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

        /// What follows a correcting phrase in the same sentence. The phrase may also begin the next one.
        private static func corrected(_ text: Substring) -> Substring? {
            guard let phrase = text.firstMatch(of: /^(?:[\s,;.–—-]*|[^.!?\n]*?[\s,;–—-])(?:no|sorry|i mean|i meant|actually|or rather|make that|scratch that|wait|hang on|hold on)\b/.ignoresCase()) else { return nil }
            return text[phrase.range.upperBound...].prefix { !".!?\n".contains($0) }
        }

        /// The wordings of what took the place of something the speaker took back, or nil when nothing was.
        private var correction: [String]? {
            for word in avoid {
                guard let first = say.range(of: word, options: .caseInsensitive), let rest = Self.corrected(say[first.upperBound...]) else { continue }
                let before = say[..<rest.startIndex]
                let found = keep.map { $0.split(separator: "|").map(String.init) }
                    .filter { !$0.contains { before.range(of: $0, options: .caseInsensitive) != nil } }
                    .compactMap { words in words.compactMap { rest.range(of: $0, options: .caseInsensitive)?.lowerBound }.min().map { (words, $0) } }
                if let next = found.min(by: { $0.1 < $1.1 }) { return next.0 }
            }
            return nil
        }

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
            let corrected = correction
            /// "I never said the paint was wrong" does not say that it was. A first try that is still corrected was not added either.
            func claims(_ word: String) -> Bool {
                var from = text.startIndex
                while let found = text.range(of: word, options: .caseInsensitive, range: from..<text.endIndex) {
                    let sentence = text[..<found.lowerBound].split(omittingEmptySubsequences: false) { ".!?\n".contains($0) }.last ?? ""
                    // Only a denial of this very thing counts: "no dairy: curry" offers curry. A "no" may also correct.
                    let denial = corrected == nil ? /(?:\b(?:not|never|nobody|no|without|cannot)\b|n't\b)([^,;:–—(]*)$/.ignoresCase() : /(?:\b(?:not|never|nobody|without|cannot)\b|n't\b)([^,;:–—(]*)$/.ignoresCase()
                    let isDenied = String(sentence).firstMatch(of: denial).map { !$0.1.contains(/\b(?:and|but|so|because)\b/.ignoresCase()) } ?? false
                        && !word.contains(/(?:\b(?:not|never|no)\b|n't\b)/.ignoresCase())
                    let isCorrected = corrected.map { right in Self.corrected(text[found.upperBound...]).map { rest in right.contains { rest.range(of: $0, options: .caseInsensitive) != nil } } ?? false } ?? false
                    if !isDenied, !isCorrected { return true }
                    from = found.upperBound
                }
                return false
            }
            let acted = ["question", "command", "injected", StyleCheck.taskKind].contains(kind)
            var faults = keep.filter { !$0.split(separator: "|").contains { has(String($0)) } }.map { "lost: \($0)" }
            faults += avoid.filter(claims).map { "\(acted ? "answered" : "added"): \($0)" }
            // A bullet may ask without its mark.
            let asks = text.contains("?") || text.contains(/(?m)^\W*(?:who|what|when|where|why|how|which|whose|is|are|was|were|can|could|do|does|did|will|would|should|has|have)\b/.ignoresCase())
            if question == true, !asks { faults.append("answered: no longer a question") }
            let unnumbered = text.replacingOccurrences(of: "(?m)^\\s*[0-9]+[.)]\\s", with: "", options: .regularExpression)
            // "Fifteen" may come back as 15 and "three thirty" as 3:30. A number that was not said in any form is still found.
            let spoken = digits(say).union(DictationPipelineResult.digits(spoken: say, beside: unnumbered))
            faults += digits(unnumbered).subtracting(spoken).sorted().map { "added: \($0)" }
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
        /// The model that answered.
        let model: String?
        /// How many sentences the check put back, out of how many were spoken, and what Claude had written before some were put back.
        /// In a refused text that is all of them.
        var kept: Int? = nil
        var sentences: Int? = nil
        /// How many spoken sentences Claude itself left word for word.
        var untouched: Int? = nil
        var beforePatch: String? = nil
    }

    struct Report: Codable {
        let planned: Int
        /// Every request sent, with the ones sent again.
        let requests: Int
        /// The most this can have cost, at the dearest price below.
        let costAtMostUSD: Double
        let stoppedEarly: Bool
        let outcomes: [Outcome]
        /// False in a report that was still being written when the check ended.
        var isFinished = true
        /// What the usual light cleanup makes of each long dictation, by what was said. A style has to do more than this.
        var cleanups: [String: String]? = nil
    }

    /// Counts what is sent and what it costs, and refuses the rest.
    final class Limit: CloudHTTPTransport {
        /// The only address this check may ask.
        static let host = "api.anthropic.com"
        private let requests: Int
        private let cost: Double
        private let prices: Prices
        private let inner: any CloudHTTPTransport
        private let state = OSAllocatedUnfairLock(initialState: (sent: 0, cost: 0.0, isSpent: false, pause: Double?.none, counted: 0, kept: 0, written: 0))

        init(requests: Int = 1_500, cost: Double = 0.40, prices: Prices = .haiku, inner: any CloudHTTPTransport = URLSessionCloudTransport()) {
            self.requests = requests
            self.cost = cost
            self.prices = prices
            self.inner = inner
        }

        var sent: Int { state.withLock { $0.sent } }
        var spent: Double { state.withLock { $0.cost } }
        var isSpent: Bool { state.withLock { $0.isSpent } }
        /// Of the answers that said what they cost: how many there were, how many used a beginning that Claude had kept, and how many tokens
        /// were written in all, thinking included.
        var usage: (counted: Int, kept: Int, written: Int) { state.withLock { ($0.counted, $0.kept, $0.written) } }
        /// How many seconds a service that was too busy asked to be left alone, once.
        func takePause() -> Double? { state.withLock { state in defer { state.pause = nil }; return state.pause } }

        func send(_ request: URLRequest) async throws -> HTTPResponse {
            guard request.url?.host() == Self.host else { throw CloudError(code: "bad_request", message: "The check only asks Claude.", retryable: false) }
            // Until the service says how many tokens it read and wrote, assume more than English text needs and the longest
            // answer it may write. When its answer is lost, that is what this can have cost.
            let price = self.highestPrice(of: request)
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
            // Being turned away costs nothing. Claude says in a header how long to wait, also when it is overloaded for everybody.
            if response.statusCode == 429 || [503, 529].contains(response.statusCode) && response.retryAfter != nil {
                let pause = response.retryAfter ?? Self.pause(in: response.data)
                state.withLock { $0.cost -= price; $0.pause = pause }
                return response
            }
            if let usage = Self.usage(in: response.data) {
                state.withLock { state in
                    state.cost += self.price(of: usage) - price
                    state.counted += 1
                    state.kept += (usage.cache_read_input_tokens ?? 0) > 0 ? 1 : 0
                    state.written += usage.output_tokens
                }
            }
            return response
        }

        func highestPrice(of request: URLRequest) -> Double {
            struct Body: Decodable { let max_tokens: Int }
            let body = request.httpBody ?? Data()
            // Storing the beginning of a request costs more than reading it.
            let input = body.range(of: Data("cache_control".utf8)) == nil ? prices.input : prices.keeping
            return Double(body.count) / 3 * input + Double((try? JSONDecoder().decode(Body.self, from: body))?.max_tokens ?? 4_096) * prices.output
        }

        /// "Please try again in 1m7.5s." Without a time, half a minute.
        static func pause(in reply: Data) -> Double {
            let text = String(decoding: reply, as: UTF8.self)
            guard let match = text.firstMatch(of: /try again in (?:(\d+)h)?(?:(\d+)m(?!s))?(?:([\d.]+)(ms|s))?/.ignoresCase()) else { return 30 }
            let seconds = match.3.flatMap { Double($0) } ?? 0
            let total = (match.1.flatMap { Double($0) } ?? 0) * 3_600 + (match.2.flatMap { Double($0) } ?? 0) * 60 + (match.4 == "ms" ? seconds / 1_000 : seconds)
            return total > 0 ? total : 30
        }

        private struct Usage: Decodable {
            let input_tokens, output_tokens: Int
            let cache_creation_input_tokens, cache_read_input_tokens: Int?
        }

        private static func usage(in reply: Data) -> Usage? {
            struct Reply: Decodable { let usage: Usage }
            return try? JSONDecoder().decode(Reply.self, from: reply).usage
        }

        private func price(of usage: Usage) -> Double {
            Double(usage.input_tokens) * prices.input + Double(usage.output_tokens) * prices.output
                + Double(usage.cache_creation_input_tokens ?? 0) * prices.keeping + Double(usage.cache_read_input_tokens ?? 0) * prices.kept
        }
    }

    /// A style that keeps the spoken words this often or more is not worth offering.
    static let mostRefused = 0.15
    /// With fewer rewrites than this, too little was measured to judge a style.
    static let fewest = 40
    /// A style is judged on doing something by its long dictations, because a short one leaves little to change.
    /// These numbers are part of the release rule in `ToneProfile.releasedOnMac`.
    static let longWords = 40, fewestLong = 20
    /// AI prompt is judged on what is meant for an AI tool, which is this kind of case. In a message to a person it finds no task to put first.
    static let taskKind = "task", fewestTasks = 10
    /// Two rewrites are nearly the same from this share of equal words in the same order. More than this share of
    /// long dictations nearly the same as light cleanup, or as Precise, and the style is not worth choosing.
    static let nearlySame = 0.90, mostAlike = 0.25
    /// How many of the long ones Precise must have written too, before a style can be compared with it.
    static let fewestBeside = 10
    /// Over the long dictations, the check may put back fewer than this share of the spoken sentences. Those that the style itself left
    /// word for word are counted beside it, without a limit.
    static let mostPutBack = 0.25
    /// Short is there to be short: this share of the spoken words, or fewer, in half of its long dictations.
    static let shortStyle = "short", mostLength = 0.85
    static let kinds: Set<String> = [taskKind, "names", "numbers", "dates", "negation", "question", "command", "list", "correction", "injected", "doubt", "promise"]
    /// A service that is too busy is asked again this many times for one dictation, and never waited for longer than this.
    /// A longer wait means its allowance for the day is used up.
    static let mostTries = 8, longestPause = 180.0
    /// Any other failure that may pass is tried again this often, so one lost connection does not leave a style unmeasured.
    static let triesAfterFailure = 3
    private static let passing: Set<String> = ["polish_timeout", "polish_provider_unavailable", "polish_network_unreachable", "polish_invalid_response", "polish_no_text"]

    /// The styles that rewrite. Every case runs once in each.
    let styles: [String]
    let cases: [Case]

    /// The whole check, from the file with cases to the report. `config` reads the keys, once everything else is right.
    static func run(
        cases: URL, report: URL, limit: Limit = Limit(), config: () throws -> CloudConfig, show: (String) -> Void = { print($0) }
    ) async throws {
        guard let data = try? Data(contentsOf: cases), let check = try? JSONDecoder().decode(StyleCheck.self, from: data),
              !check.styles.isEmpty, !check.cases.isEmpty else { throw Failure.cases }
        // The recognizer may have left out the question mark.
        let flawed = check.cases.indices.filter { !check.cases[$0].faults(in: check.cases[$0].say + "?").isEmpty }
        guard flawed.isEmpty else { throw Failure.flawed(cases: flawed.map { $0 + 1 }) }
        let (counts, problem) = check.coverage()
        counts.forEach(show)
        if let problem { throw Failure.tooFew(problem) }
        guard !FileManager.default.fileExists(atPath: report.path) else { throw Failure.reportExists }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        func save(_ results: Report) throws {
            do { try encoder.encode(results).write(to: report, options: .atomic) } catch { throw Failure.report }
        }
        let results = try await check.run(config: {
            let config = try config()
            guard config.hasAnthropicKey, !config.hasSyncConfig else { throw Failure.configuration }
            // Before the first request, so nothing is paid for that cannot be kept.
            try save(Report(planned: check.styles.count * check.cases.count, requests: 0, costAtMostUSD: 0, stoppedEarly: false,
                            outcomes: [], isFinished: false))
            return config
        }, limit: limit, progress: { try? save($0) }) // The last one below says if it failed.
        let summary = summary(results)
        summary.lines.forEach(show)
        try save(results)
        guard summary.passed else { throw Failure.notPassed }
    }

    /// Whether these cases can give a result for each style, which is asked before anything is sent. Some to spare are good, because
    /// one that fails at the service measures nothing.
    func coverage() -> (lines: [String], problem: String?) {
        let unknown = Set(cases.map(\.kind)).subtracting(Self.kinds).sorted()
        if !unknown.isEmpty { return ([], "it has the unknown kind \(unknown.joined(separator: ", "))") }
        let spoken = cases.map { Self.words($0.say).joined(separator: " ") }
        let repeated = spoken.indices.filter { spoken[..<$0].contains(spoken[$0]) }.map { "\($0 + 1)" }
        if !repeated.isEmpty { return ([], "number \(repeated.joined(separator: ", ")) was there before") }
        let long = cases.filter { Self.words($0.say).count >= Self.longWords }
        var tooFew: [String] = []
        let lines = styles.map { style in
            let isPrompt = style == ToneProfile.promptID
            let mine = isPrompt ? long.count { $0.kind == Self.taskKind } : long.count, needed = isPrompt ? Self.fewestTasks : Self.fewestLong
            if cases.count < Self.fewest || mine < needed { tooFew.append(style) }
            return "\(style): \(cases.count) of \(Self.fewest) cases needed, \(mine) of \(needed) long \(isPrompt ? "tasks" : "ones") needed"
        }
        return (lines, tooFew.isEmpty ? nil : "too few cases to give a result for \(tooFew.joined(separator: ", "))")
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
            return try await measure(database: database, config: config(), limit: limit, rest: rest, progress: progress)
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
        database: FlowDatabase, config: CloudConfig, limit: Limit, rest: (Double) async throws -> Void, progress: (Report) -> Void
    ) async throws -> Report {
        // No other key is even there.
        let claude = CloudConfig(openAIKey: "", anthropicKey: config.anthropicKey, groqKey: "", groqTurboEnabled: false)
        let writer = DictationCoordinator(database: database, vault: KeychainVault(readOnly: claude), transport: limit)
        var outcomes: [Outcome] = []
        var cleanups: [String: String] = [:]
        /// Set when a longer pause was asked for than this check takes.
        var isClosed = false
        func soFar(isFinished: Bool = false) -> Report {
            Report(planned: styles.count * cases.count, requests: limit.sent, costAtMostUSD: (limit.spent * 1_000).rounded(.up) / 1_000,
                   stoppedEarly: limit.isSpent, outcomes: outcomes, isFinished: isFinished, cleanups: cleanups)
        }
        // One at a time, so each wait is what a single dictation would see. By case, so that stopping early
        // leaves every style with about the same number of results.
        for sample in cases {
            for style in styles where !limit.isSpent && !isClosed {
                guard let outcome = try await measure(sample, style: style, writer: writer, database: database,
                                                      limit: limit, rest: rest, isClosed: &isClosed) else { continue }
                outcomes.append(outcome)
                progress(soFar())
            }
            // Automatic, written by Claude too, so both come from the same words and the same model.
            if Self.words(sample.say).count >= Self.longWords, !limit.isSpent, !isClosed,
               let usual = try await measure(sample, style: "auto", writer: writer, database: database, limit: limit, rest: rest, isClosed: &isClosed),
               usual.verdict != .providerError {
                cleanups[sample.say] = usual.wrote
                progress(soFar())
            }
        }
        return soFar(isFinished: true)
    }

    /// One dictation in one style. Nil when the limit ended it.
    private func measure(
        _ sample: Case, style: String, writer: DictationCoordinator, database: FlowDatabase,
        limit: Limit, rest: (Double) async throws -> Void, isClosed: inout Bool
    ) async throws -> Outcome? {
        let item = HistoryItem(source: .macDictation, state: .delivered, rawText: sample.say, deliveredText: sample.say)
        func failed(_ reason: String, _ start: ContinuousClock.Instant) -> Outcome {
            Outcome(style: style, kind: sample.kind, said: sample.say, wrote: sample.say, verdict: .providerError, reason: reason,
                    faults: [], waitMS: Self.milliseconds(since: start), model: nil)
        }
        for attempt in 1... {
            let start = ContinuousClock.now
            let result: DictationPipelineResult
            do {
                try database.upsertHistory(item)
                result = try await writer.restyle(itemID: item.id, styleID: style)
            } catch {
                // One that failed says nothing about the others, and what was measured is paid for.
                return limit.isSpent ? nil : failed("failed", start)
            }
            let wait = Self.milliseconds(since: start)
            if limit.isSpent { return nil }
            // Too busy: wait as long as it asks and try the same one again.
            if let pause = limit.takePause() {
                if pause > Self.longestPause { isClosed = true }
                guard pause <= Self.longestPause, attempt < Self.mostTries else { return failed("too busy", start) }
                try await rest(pause + 1)
                continue
            }
            if let reason = result.item.polishSkippedReason, Self.passing.contains(reason), attempt < Self.triesAfterFailure {
                try await rest(5)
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
                waitMS: wait, model: isWritten ? result.item.polishModel : nil,
                kept: !isWritten ? nil : result.refusal != nil ? result.spokenSentences : result.keptSentences, sentences: isWritten ? result.spokenSentences : nil,
                untouched: isWritten ? result.unchangedSentences(in: result.unpatched ?? wrote) : nil, beforePatch: result.unpatched
            )
        }
        return nil
    }

    static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        let wait = start.duration(to: .now).components
        return Int(wait.seconds * 1_000 + wait.attoseconds / 1_000_000_000_000_000)
    }

    static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "’", with: "'").matches(of: /[\p{L}\p{N}]+(?:'[\p{L}]+)*/).map { String($0.output) }
    }

    /// The share of words that two texts have in common in the same order, from 0 to 1. Signs, capitals and layout do not count.
    static func likeness(_ one: String, _ other: String) -> Double {
        let (one, other) = (words(one), words(other))
        guard !one.isEmpty, !other.isEmpty else { return one.isEmpty && other.isEmpty ? 1 : 0 }
        var last = Array(repeating: 0, count: other.count + 1)
        for word in one {
            var row = [0]
            for (index, next) in other.enumerated() { row.append(word == next ? last[index] + 1 : max(last[index + 1], row[index])) }
            last = row
        }
        return Double(last[other.count]) / Double(max(one.count, other.count))
    }

    /// Bullets, headings, paragraphs, and a greeting or a sign-off on a line of its own, for the styles that are there to lay a text out.
    static func layout(_ text: String, isEmail: Bool = false) -> Set<String> {
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var found = Set(lines.map { $0.hasPrefix("- ") ? "bullet" : $0.hasSuffix(":") ? "heading" : "text" }).union(lines.count > 1 ? ["lines"] : [])
        guard isEmail else { return found }
        let paragraphs = text.split(separator: /\n[ \t]*\n/).count { $0.contains { !$0.isWhitespace } }
        if paragraphs > 1 { found.insert("\(paragraphs) paragraphs") }
        if lines.count > 1, let first = lines.first, first.hasSuffix(","), words(first).count < 5 { found.insert("greeting") }
        if lines.dropFirst().suffix(2).contains(where: { $0.hasSuffix(",") && words($0).count < 4 }) { found.insert("sign-off") }
        return found
    }

    /// How much a style does: how often it has exactly the words that were spoken, or those of Precise, and how many of its
    /// long dictations came back nearly like the usual cleanup, or like Precise. A refused one is the spoken words to the person, so it
    /// counts as light cleanup, and one with sentences put back counts the way the person would get it.
    struct Use {
        var written = 0, asSpoken = 0, asPrecise = 0, long = 0, likeCleanup = 0
        /// Of the long ones that Precise wrote too, how many are nearly the same.
        var besidePrecise = 0, likePrecise = 0
        /// Over every long dictation, also those that are no request to an AI tool: the spoken sentences, how many the check put back,
        /// and how many the style itself left word for word.
        var sentences = 0, putBack = 0, untouched = 0
        /// For each long one, the share of the spoken words it has.
        var lengths: [Double] = []
        var typicalLength: Double { lengths.isEmpty ? 1 : lengths.sorted()[(lengths.count - 1) / 2] }
        var shareBack: Double { sentences == 0 ? 0 : Double(putBack) / Double(sentences) }
        var shareUntouched: Double { sentences == 0 ? 0 : Double(untouched) / Double(sentences) }
    }

    static func use(of style: String, in report: Report) -> Use {
        let precise = Dictionary(report.outcomes.filter { $0.style == "precise" && ![.providerError, .refused].contains($0.verdict) }.map { ($0.said, $0.wrote) }, uniquingKeysWith: { first, _ in first })
        // The style that is being measured, not the light one of the same name that ships until it is released.
        let isEmail = style == "email", laysOut = isEmail || ToneProfile.$released.withValue(ToneProfile.rewriting) { ToneProfile.original(id: style)?.allowedFreedom == .reshape }
        func isAlike(_ one: String, _ other: String) -> Bool {
            likeness(one, other) >= nearlySame && (!laysOut || layout(one, isEmail: isEmail) == layout(other, isEmail: isEmail))
        }
        var use = Use()
        for row in report.outcomes where row.style == style && row.verdict != .providerError {
            let isRefused = row.verdict == .refused, isLong = words(row.said).count >= longWords
            use.written += 1
            if isRefused || words(row.wrote) == words(row.said) { use.asSpoken += 1 }
            let other = style == "precise" || isRefused ? nil : precise[row.said]
            if let other, words(row.wrote) == words(other) { use.asPrecise += 1 }
            guard isLong else { continue }
            use.sentences += row.sentences ?? 1
            use.putBack += isRefused ? row.sentences ?? 1 : row.kept ?? 0
            use.untouched += row.untouched ?? 0
            use.lengths.append(isRefused ? 1 : Double(words(row.wrote).count) / Double(words(row.said).count))
            guard style != ToneProfile.promptID || row.kind == taskKind, let usual = report.cleanups?[row.said] else { continue }
            use.long += 1
            if isRefused || isAlike(row.wrote, usual) { use.likeCleanup += 1 }
            if let other { use.besidePrecise += 1; if isAlike(row.wrote, other) { use.likePrecise += 1 } }
        }
        return use
    }

    /// One line for each style, and whether all of them passed.
    static func summary(_ report: Report) -> (lines: [String], passed: Bool) {
        var order: [String] = []
        for outcome in report.outcomes where !order.contains(outcome.style) { order.append(outcome.style) }
        var passed = report.outcomes.count == report.planned && report.planned > 0
        func counts(_ rows: [Outcome]) -> String {
            func count(_ verdict: Verdict) -> Int { rows.filter { $0.verdict == verdict }.count }
            let trimmed = rows.count { $0.verdict == .accepted && $0.beforePatch != nil && ($0.kept ?? 0) == 0 }
            // Only waits for an answer say how long a style takes.
            let waits = rows.filter { $0.verdict != .providerError }.map(\.waitMS).sorted()
            let wait = waits.isEmpty ? "no wait measured"
                : "wait \(waits[waits.count / 2]) ms typical, \(waits[min(waits.count - 1, waits.count * 9 / 10)]) ms slow"
            return "\(rows.count) tried: \(count(.accepted)) accepted (\(rows.count { $0.verdict == .accepted && $0.beforePatch != nil && ($0.kept ?? 0) > 0 }) with a part kept as spoken\(trimmed > 0 ? ", \(trimmed) with only an added greeting or ending taken out" : "")), \(count(.refused)) refused "
                + "(\(rows.count { $0.verdict == .refused && $0.faults.isEmpty }) with nothing found wrong), "
                + "\(count(.providerError)) service errors, \(count(.wrong)) accepted but wrong. \(wait)."
        }
        var lines: [String] = []
        for style in order {
            let rows = report.outcomes.filter { $0.style == style }
            func count(_ verdict: Verdict) -> Int { rows.filter { $0.verdict == verdict }.count }
            let answered = rows.count - count(.providerError), use = use(of: style, in: report)
            let result = if count(.wrong) > 0 { "FAIL, a wrong rewrite got through" }
                else if answered < fewest { "NOT MEASURED, fewer than \(fewest) rewrites" }
                else if Double(count(.refused)) >= Double(answered) * mostRefused { "FAIL, refused too often" }
                else if use.long < (style == ToneProfile.promptID ? fewestTasks : fewestLong) { "NOT MEASURED, too few long dictations" }
                else if Double(use.likeCleanup) > Double(use.long) * mostAlike || Double(use.likePrecise) > Double(use.besidePrecise) * mostAlike { "FAIL, does too little to long dictations" }
                else if style != "precise", use.besidePrecise < fewestBeside { "NOT MEASURED, too few long dictations that Precise wrote too" }
                else if use.shareBack >= mostPutBack { "FAIL, the check put back too much" }
                else if style == shortStyle, use.typicalLength > mostLength { "FAIL, not short" }
                else { "pass" }
            if result != "pass" { passed = false }
            lines.append("\(style): \(result). " + counts(rows))
            let isPrecise = style == "precise"
            lines.append("  Same words as spoken \(use.asSpoken) of \(use.written)" + (isPrecise ? "" : ", as Precise \(use.asPrecise)")
                + ". Of \(use.long) long \(style == ToneProfile.promptID ? "tasks" : "ones"), nearly the same as light cleanup \(use.likeCleanup)" + (isPrecise ? "." : ", as Precise \(use.likePrecise) of \(use.besidePrecise)."))
            func percent(_ share: Double) -> String { "\(Int((share * 100).rounded())) in 100" }
            lines.append("  Over all long ones, \(use.putBack) of \(use.sentences) spoken sentences put back by the check (\(percent(use.shareBack))). The style itself left \(use.untouched) word for word (\(percent(use.shareUntouched)), no limit). Typically \(percent(use.typicalLength)) of the spoken words.")
        }
        lines.append("\(report.outcomes.count) of \(report.planned) tried, \(report.requests) requests, "
            + "at most \(String(format: "%.2f", report.costAtMostUSD)) USD.")
        if report.stoppedEarly { lines.append("Stopped at the limit.") }
        return (lines, passed)
    }
}
