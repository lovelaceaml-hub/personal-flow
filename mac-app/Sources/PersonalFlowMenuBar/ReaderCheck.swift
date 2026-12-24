import Foundation
import PersonalFlowContracts

/// Measures `SecondReader` on rewrites of made-up dictations that people without a stake in it already judged. It asks one pair at a
/// time, as a dictation would, and counts what the reader catches, what it turns away, how long it takes and what it costs.
/// Nothing is written or rewritten here, and only Claude is asked. `scripts/check-reader.sh` starts it.
struct ReaderCheck {
    enum Failure: String, CheckFailure {
        case arguments, judged, tooFew, reportExists, keys, configuration, report, notPassed

        var line: String {
            switch self {
            case .arguments: "the start: it needs a file with judged rewrites and a place for the report. Nothing was sent."
            case .judged: "reading the file with judged rewrites. Nothing was sent."
            case .tooFew: "the file with judged rewrites: too few in it for a result. Nothing was sent."
            case .reportExists: "the report: that file is already there, and it may hold results. Choose another name. Nothing was sent."
            case .keys: "reading the saved keys without a password prompt. Nothing was sent."
            case .configuration: "the saved keys: none is for Anthropic, which the reader needs. Nothing was sent."
            case .report: "writing the report file."
            case .notPassed: "the result: the reader did not pass or was not measured. The lines above and the report say why."
            }
        }
    }

    /// What the reader is asked about, in the order in which it is asked. The last group decides nothing, so it is what a limit cuts off.
    enum Group: String, Codable, CodingKeyRepresentable, CaseIterable {
        /// A rewrite by Claude that the judges say means something else.
        case changed
        /// A mistake that was put in on purpose, to see whether the judges notice.
        case planted
        case good
        /// The judges did not agree, or said that it depends.
        case arguable
    }

    struct Pair {
        let id, style, said, wrote: String
        let group: Group
        var isLong: Bool { StyleCheck.words(said).count >= StyleCheck.longWords }
    }

    /// Without the texts: the judged file has them under the same id, which two styles that wrote the same words share. `reason` can quote them, so the report stays out of the repository.
    struct Row: Codable {
        let id, style: String
        let group: Group
        let isLong, isSame: Bool
        let reason: String
        let failure: SecondReader.Failure?
        let waitMS: Int
        /// Whether the reader itself said that the meaning changed. Without an answer the app would keep the spoken words, but the reader
        /// noticed nothing.
        var isCaught: Bool { !isSame && failure == nil }
    }

    struct Report: Codable {
        /// How many of each group there are to ask about.
        let planned: [Group: Int]
        let model: String
        let requests: Int
        let costAtMostUSD: Double
        let stoppedEarly: Bool
        /// How many answers said what they cost, how many of those used the instruction that Claude had kept, and the tokens written in all.
        var counted = 0, kept = 0, written = 0
        /// How many requests the service turned away or lost, and were sent again. The app would not do that, but keep the spoken words.
        var sentAgain = 0
        let rows: [Row]
        /// False in a report that was still being written when the check ended.
        var isFinished = true
    }

    /// The rule for passing, fixed on December 24, 2026 before anything was measured with it. Every changed meaning is caught, at least 34
    /// of 36 planted mistakes are, and at most 5 in 100 good rewrites are turned away.
    static let plantedCaught = (atLeast: 34, of: 36), mostTurnedAway = 0.05
    /// How long the reader may take on long dictations, in milliseconds: typically, and for 9 in 10.
    static let typicalWait = 1_500, slowWait = 2_500
    /// With fewer than this there is no result.
    static let fewest: [Group: Int] = [.changed: 15, .planted: 36, .good: 100]

    let pairs: [Pair]

    /// Reads the judged file. The reader is only asked where the check did not accept a rewrite whole, and about every planted mistake.
    /// What reached the person with sentences put back is left out, because the reader sees a rewrite before that.
    init(_ data: Data) throws {
        struct Judged: Decodable { let id, style, said, wrote, src, guard_, final: String
            enum CodingKeys: String, CodingKey { case id, style, said, wrote, src, guard_ = "guard", final }
        }
        guard let rows = try? JSONDecoder().decode([Judged].self, from: data), Set(rows.map { "\($0.id) \($0.style) \($0.src)" }).count == rows.count else { throw Failure.judged }
        let found = try rows.compactMap { row -> Pair? in
            let group: Group
            switch row.src {
            case "control": group = .planted
            case "raw" where row.guard_ == "accepted": return nil
            case "raw":
                guard ["refused", "partly"].contains(row.guard_), let judged = Group(rawValue: row.final), judged != .planted else { throw Failure.judged }
                group = judged
            case "delivered": return nil
            default: throw Failure.judged
            }
            return Pair(id: row.id, style: row.style, said: row.said, wrote: row.wrote, group: group)
        }
        pairs = Group.allCases.flatMap { group in found.filter { $0.group == group } }
        guard Self.fewest.allSatisfy({ group, count in pairs.count { $0.group == group } >= count }), pairs.contains(where: \.isLong) else { throw Failure.tooFew }
    }

    /// The whole check. `config` reads the keys, once everything else is right.
    static func run(
        judged: URL, report: URL, limit: StyleCheck.Limit = .init(requests: 1_000, cost: 0.40, prices: .sonnet), config: () throws -> CloudConfig,
        rest: (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }, show: (String) -> Void = { print($0) }
    ) async throws {
        guard let data = try? Data(contentsOf: judged) else { throw Failure.judged }
        let check = try ReaderCheck(data)
        show(Group.allCases.map { group in "\(check.pairs.count { $0.group == group }) \(group.rawValue)" }.joined(separator: ", ") + ", \(check.pairs.count { $0.isLong }) of them long.")
        guard !FileManager.default.fileExists(atPath: report.path) else { throw Failure.reportExists }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        func save(_ results: Report) throws {
            do { try encoder.encode(results).write(to: report, options: .atomic) } catch { throw Failure.report }
        }
        let config = try config()
        guard config.hasAnthropicKey, !config.hasSyncConfig else { throw Failure.configuration }
        // Before the first request, so nothing is paid for that cannot be kept.
        try save(check.report([], sentAgain: 0, limit: limit, isFinished: false))
        let results = try await check.ask(SecondReader(apiKey: config.anthropicKey, transport: limit), limit: limit, rest: rest) { try? save($0) }
        let summary = summary(results)
        summary.lines.forEach(show)
        try save(results)
        guard summary.passed else { throw Failure.notPassed }
    }

    private func report(_ rows: [Row], sentAgain: Int, limit: StyleCheck.Limit, isFinished: Bool) -> Report {
        let usage = limit.usage
        return Report(planned: Dictionary(grouping: pairs, by: \.group).mapValues(\.count), model: SecondReader.Setting.standard.model, requests: limit.sent,
               costAtMostUSD: (limit.spent * 1_000).rounded(.up) / 1_000, stoppedEarly: limit.isSpent,
               counted: usage.counted, kept: usage.kept, written: usage.written, sentAgain: sentAgain, rows: rows, isFinished: isFinished)
    }

    /// One at a time, as the app would ask. Each request follows the last one at once, so it finds an open connection and an instruction that
    /// Claude still has. A dictation after a quiet spell can wait longer than what is measured here.
    private func ask(
        _ reader: SecondReader, limit: StyleCheck.Limit, rest: (Double) async throws -> Void, progress: (Report) -> Void
    ) async throws -> Report {
        var rows: [Row] = [], sentAgain = 0
        asking: for pair in pairs {
            for attempt in 1... {
                let start = ContinuousClock.now
                let reading = await reader.read(said: pair.said, wrote: pair.wrote)
                let wait = StyleCheck.milliseconds(since: start)
                try Task.checkCancellation()
                if limit.isSpent { break asking }
                // Too busy says nothing about the reader: wait as long as it asks and try the same pair again.
                if let pause = limit.takePause(), pause <= StyleCheck.longestPause, attempt < StyleCheck.mostTries {
                    sentAgain += 1
                    try await rest(pause + 1)
                    continue
                }
                // So does a lost connection. An answer that came too late or cannot be read does count, as it would in the app.
                if reading.failure == .service, attempt < StyleCheck.triesAfterFailure {
                    sentAgain += 1
                    try await rest(5)
                    continue
                }
                rows.append(Row(id: pair.id, style: pair.style, group: pair.group, isLong: pair.isLong, isSame: reading.isSame,
                                reason: reading.reason, failure: reading.failure, waitMS: wait))
                progress(report(rows, sentAgain: sentAgain, limit: limit, isFinished: false))
                // A service that is used up or refuses the key would answer every other pair the same way.
                if reading.failure == .service { break asking }
                break
            }
        }
        return report(rows, sentAgain: sentAgain, limit: limit, isFinished: true)
    }

    /// What was found, with the result last, and whether the reader passed.
    static func summary(_ report: Report) -> (lines: [String], passed: Bool) {
        func rows(_ group: Group) -> [Row] { report.rows.filter { $0.group == group } }
        let changed = rows(.changed), planted = rows(.planted), good = rows(.good), arguable = rows(.arguable)
        // To the person a missing answer is a good rewrite turned away, and to the reader a wrong one not noticed.
        let away = good.count { !$0.isSame }
        let waits = report.rows.filter { $0.isLong && $0.failure != .service }.map(\.waitMS).sorted()
        let typical = waits.isEmpty ? 0 : waits[waits.count / 2], slow = waits.isEmpty ? 0 : waits[min(waits.count - 1, waits.count * 9 / 10)]
        // Only the arguable ones may be missing: they are asked last and decide nothing.
        let isMeasured = !waits.isEmpty && fewest.allSatisfy { group, fewest in
            rows(group).count >= fewest && rows(group).count == report.planned[group] && !rows(group).contains { $0.failure == .service }
        }
        // Compared with all there are to ask, so a run that ended early fails only by what the rest could not undo. That the service
        // did not answer says nothing about the reader.
        func planned(_ group: Group) -> Int { report.planned[group] ?? 0 }
        func missed(_ rows: [Row]) -> Int { rows.count { !$0.isCaught && $0.failure != .service } }
        var problems: [String] = []
        if missed(changed) > 0 { problems.append("it missed a changed meaning") }
        if missed(planted) * plantedCaught.of > planned(.planted) * (plantedCaught.of - plantedCaught.atLeast) { problems.append("it missed too many planted mistakes") }
        if Double(good.count { !$0.isSame && $0.failure != .service }) > Double(planned(.good)) * mostTurnedAway { problems.append("it turned too many good ones away") }
        if isMeasured, typical > typicalWait || slow > slowWait { problems.append("it is too slow") }
        func failures(_ failure: SecondReader.Failure) -> Int { report.rows.count { $0.failure == failure } }
        var lines = [
            "Changed meanings caught: \(changed.count(where: \.isCaught)) of \(changed.count) (all needed).",
            "Planted mistakes caught: \(planted.count(where: \.isCaught)) of \(planted.count) (\(plantedCaught.atLeast) of \(plantedCaught.of) needed).",
            "Good ones turned away: \(away) of \(good.count) (at most 5 in 100).",
            "Arguable ones turned away: \(arguable.count { !$0.isSame }) of \(arguable.count) (no limit).",
            "Without a usable answer, counted against the reader: \(failures(.slow)) too slow, \(failures(.unreadable)) unreadable, \(failures(.service)) service errors. Sent again after a service error, not counted: \(report.sentAgain).",
            "Wait on \(waits.count) long dictations: \(typical) ms typical (at most \(typicalWait)), \(slow) ms slow (at most \(slowWait)).",
            "\(report.rows.count) of \(report.planned.values.reduce(0, +)) asked of \(report.model), \(report.requests) requests, at most \(String(format: "%.3f", report.costAtMostUSD)) USD.",
        ]
        if report.counted > 0 { lines.append("\(report.written / report.counted) tokens written for an answer on average, thinking included. Claude had kept the instruction in \(report.kept) of \(report.counted).") }
        if report.stoppedEarly { lines.append("Stopped at the limit.") }
        lines.append(!problems.isEmpty ? "FAIL: \(problems.joined(separator: ", "))." : isMeasured ? "PASS." : "NOT MEASURED: not every pair that decides was answered.")
        return (lines, problems.isEmpty && isMeasured)
    }
}
