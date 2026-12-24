import Foundation
import os
import PersonalFlowContracts
@testable import PersonalFlowMenuBar
import Testing

@Suite struct ReaderCheckTests {
    /// Answers "different" where the rewrite says "Tuesday", unless told otherwise.
    private final class Reader: CloudHTTPTransport {
        private let asked = OSAllocatedUnfairLock(initialState: [String]())
        private let answer: @Sendable (Int, String) throws -> HTTPResponse
        init(_ answer: @escaping @Sendable (Int, String) throws -> HTTPResponse = { _, wrote in ReaderCheckTests.reply(wrote.contains("Tuesday") ? "different: the day" : "same") }) { self.answer = answer }
        var texts: [String] { asked.withLock { $0 } }
        func send(_ request: URLRequest) async throws -> HTTPResponse {
            let body = try #require(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
            let content = try #require((body["messages"] as? [[String: Any]])?.first?["content"] as? String)
            let wrote = try #require(JSONDecoder().decode([String: String].self, from: Data(content.utf8))["wrote"])
            return try answer(asked.withLock { $0.append(wrote); return $0.count }, wrote)
        }
    }

    private static func reply(_ text: String, status: Int = 200, pause: Double? = nil) -> HTTPResponse {
        let body: [String: Any] = ["content": [["type": "text", "text": text]], "stop_reason": "end_turn",
                                   "usage": ["input_tokens": 200, "output_tokens": 10, "cache_read_input_tokens": 600]]
        return HTTPResponse(statusCode: status, data: try! JSONSerialization.data(withJSONObject: body), retryAfter: pause)
    }

    private static let spoken = "so the market opens on Monday " + Array(repeating: "and we bring the big table", count: 7).joined(separator: " ")

    /// Made-up rows in the shape of a judged file, the ones to ask about in another order than they are asked.
    private func judged(good: Int = 100, changed: Int = 15, planted: Int = 36, arguable: Int = 4) -> [[String: Any]] {
        var rows: [[String: Any]] = []
        func add(_ count: Int, _ src: String, _ check: String, _ final: String, _ wrote: String) {
            for _ in 0..<count {
                rows.append(["id": "r\(rows.count)", "n": 1, "style": "precise", "said": Self.spoken, "wrote": "\(wrote) \(rows.count)", "src": src, "guard": check, "final": final, "reason": NSNull()])
            }
        }
        add(arguable, "raw", "partly", "arguable", "Arguable")
        add(good, "raw", "refused", "good", "Good")
        add(planted, "control", "swap", "changed", "Planted, Tuesday")
        add(3, "raw", "accepted", "good", "Accepted")
        add(3, "delivered", "partly", "good", "Delivered")
        add(changed, "raw", "refused", "changed", "Changed, Tuesday")
        return rows
    }

    private func file() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json") }

    private struct Result { let lines: [String], failure: ReaderCheck.Failure?, report: ReaderCheck.Report?, limit: StyleCheck.Limit, rests: [Double] }

    private func run(_ reader: Reader, rows: [[String: Any]]? = nil, cost: Double = 0.40, requests: Int = 1_000, keys: CloudConfig = CloudConfig(anthropicKey: "a", groqTurboEnabled: false)) async throws -> Result {
        let source = file(), report = file()
        defer { for url in [source, report] { try? FileManager.default.removeItem(at: url) } }
        try JSONSerialization.data(withJSONObject: rows ?? judged()).write(to: source)
        let limit = StyleCheck.Limit(requests: requests, cost: cost, prices: .sonnet, inner: reader)
        var lines: [String] = [], rests: [Double] = [], failure: ReaderCheck.Failure?
        do {
            try await ReaderCheck.run(judged: source, report: report, limit: limit, config: { keys }, rest: { rests.append($0) }, show: { lines.append($0) })
        } catch let error as ReaderCheck.Failure { failure = error }
        return Result(lines: lines, failure: failure, report: try? JSONDecoder().decode(ReaderCheck.Report.self, from: Data(contentsOf: report)), limit: limit, rests: rests)
    }

    @Test func itAsksAboutTheRightOnesInTheRightOrder() async throws {
        let reader = Reader(), result = try await run(reader)
        #expect(result.failure == nil && result.lines.last == "PASS.", "\(result.lines)")
        #expect(result.lines.first == "15 changed, 36 planted, 100 good, 4 arguable, 155 of them long.")
        let kinds = reader.texts.map { String($0.prefix { $0 != "," && $0 != " " }) }
        #expect(kinds == Array(repeating: "Changed", count: 15) + Array(repeating: "Planted", count: 36) + Array(repeating: "Good", count: 100) + Array(repeating: "Arguable", count: 4))
        let report = try #require(result.report)
        #expect(report.isFinished && report.rows.count == 155 && report.planned == [.changed: 15, .planted: 36, .good: 100, .arguable: 4] && report.requests == 155)
        #expect(report.rows[0].reason == "the day" && report.rows[0].id == "r146")
        #expect(report.kept == 155 && report.written == 1_550 && result.lines.contains("10 tokens written for an answer on average, thinking included. Claude had kept the instruction in 155 of 155."))
        // 200 tokens read, 600 used again and 10 written.
        #expect(abs(result.limit.spent - 155 * (200 * 2 + 600 * 0.1 + 10 * 10) / 1_000_000) < 0.000001)
    }

    @Test func theRuleIsKeptExactly() async throws {
        /// `missed` and `away` answer wrongly for that many of a group.
        func lines(changed: Int = 0, planted: Int = 0, good: Int = 0, answer: String? = nil) async throws -> Result {
            let counts = OSAllocatedUnfairLock(initialState: ["Changed": changed, "Planted": planted, "Good": good])
            return try await run(Reader { _, wrote in
                let isWrong = counts.withLock { counts in
                    let group = counts.keys.first { wrote.hasPrefix($0) }
                    guard let group, counts[group, default: 0] > 0 else { return false }
                    counts[group, default: 0] -= 1
                    return true
                }
                if isWrong, let answer { return Self.reply(answer) }
                return Self.reply(wrote.contains("Tuesday") != isWrong ? "different: the day" : "same")
            })
        }
        let edge = try await lines(planted: 2, good: 5)
        #expect(edge.failure == nil && edge.lines.contains("Planted mistakes caught: 34 of 36 (34 of 36 needed).") && edge.lines.contains("Good ones turned away: 5 of 100 (at most 5 in 100)."))
        #expect(try await lines(changed: 1).lines.last == "FAIL: it missed a changed meaning.")
        #expect(try await lines(planted: 3).lines.last == "FAIL: it missed too many planted mistakes.")
        #expect(try await lines(good: 6).lines.last == "FAIL: it turned too many good ones away.")
        // The app would keep the spoken words then, but the reader did not see what was wrong.
        #expect(try await lines(changed: 1, answer: "hmm").lines.last == "FAIL: it missed a changed meaning.")
        #expect(try await lines(good: 6, answer: "hmm").lines.last == "FAIL: it turned too many good ones away.")
    }

    @Test func aSlowReaderFails() {
        func result(_ waits: [Int]) -> String? {
            let groups = Array(repeating: ReaderCheck.Group.changed, count: 15) + Array(repeating: .planted, count: 36) + Array(repeating: .good, count: 149)
            let rows = groups.enumerated().map { index, group in
                ReaderCheck.Row(id: "\(index)", style: "short", group: group, isLong: true, isSame: group == .good, reason: "", failure: nil, waitMS: waits[index % waits.count])
            }
            return ReaderCheck.summary(.init(planned: [.changed: 15, .planted: 36, .good: 149], model: "m", requests: 200, costAtMostUSD: 0, stoppedEarly: false, rows: rows)).lines.last
        }
        #expect(result([1_500]) == "PASS." && result([1_501]) == "FAIL: it is too slow.")
        #expect(result(Array(repeating: 900, count: 9) + [2_500]) == "PASS." && result(Array(repeating: 900, count: 9) + [2_501]) == "FAIL: it is too slow.")
    }

    @Test func itStopsAtItsLimitAndSaysWhatThatMeans() async throws {
        let few = try await run(Reader(), requests: 100)
        #expect(few.failure == .notPassed && few.report?.rows.count == 100 && few.report?.stoppedEarly == true && few.lines.last?.hasPrefix("NOT MEASURED") == true)
        // Everything that decides was asked. The arguable ones do not.
        let enough = try await run(Reader(), requests: 151)
        #expect(enough.failure == nil && enough.lines.suffix(2) == ["Stopped at the limit.", "PASS."])
        // What was asked so far cannot fail it as long as the rest could still make up for it.
        let early = try await run(Reader { _, wrote in Self.reply(wrote.contains("Tuesday") != wrote.hasPrefix("Good") ? "different: the day" : "same") }, requests: 55)
        #expect(early.lines.last?.hasPrefix("NOT MEASURED") == true && early.lines.contains("Good ones turned away: 4 of 4 (at most 5 in 100)."))
        let wrong = try await run(Reader { _, _ in Self.reply("same") }, requests: 5)
        #expect(wrong.lines.last == "FAIL: it missed a changed meaning.")
        let dear = try await run(Reader { _, _ in throw URLError(.timedOut) }, cost: 0.02)
        #expect(dear.failure == .notPassed && dear.limit.spent < 0.02)
    }

    @Test func aBusyServiceIsWaitedForAndABrokenOneLeftAlone() async throws {
        let busy = try await run(Reader { count, wrote in
            count == 1 ? Self.reply("", status: 429, pause: 7) : count == 3 ? Self.reply("", status: 500) : Self.reply(wrote.contains("Tuesday") ? "different: the day" : "same")
        })
        #expect(busy.failure == nil && busy.rests == [8, 5] && busy.report?.requests == 157 && busy.report?.sentAgain == 2)
        let broken = Reader { _, _ in Self.reply("", status: 401) }, result = try await run(broken)
        #expect(result.failure == .notPassed && broken.texts.count == 3 && result.report?.rows.count == 1 && result.lines.last?.hasPrefix("NOT MEASURED") == true)
        let closed = Reader { _, _ in Self.reply("", status: 429, pause: 3_600) }
        #expect(try await run(closed).failure == .notPassed)
        #expect(closed.texts.count <= 3)
    }

    @Test func nothingIsSentWhenSomethingIsWrongBeforehand() async throws {
        let reader = Reader()
        var unknown = judged(), twice = judged()
        unknown[0]["final"] = "maybe"
        twice[1]["id"] = twice[0]["id"]
        #expect(try await run(reader, rows: unknown).failure == .judged)
        #expect(try await run(reader, rows: twice).failure == .judged)
        #expect(try await run(reader, rows: judged(planted: 35)).failure == .tooFew)
        #expect(try await run(reader, keys: CloudConfig(groqKey: "g", groqTurboEnabled: true)).failure == .configuration)
        #expect(reader.texts.isEmpty)
        // A report that is there is not touched, and the keys are not read.
        let source = file(), report = file()
        defer { for url in [source, report] { try? FileManager.default.removeItem(at: url) } }
        try JSONSerialization.data(withJSONObject: judged()).write(to: source)
        try Data("mine".utf8).write(to: report)
        await #expect(throws: ReaderCheck.Failure.reportExists) {
            try await ReaderCheck.run(judged: source, report: report, config: { Issue.record("The keys were read."); throw ReaderCheck.Failure.keys }, show: { _ in })
        }
        #expect(try String(contentsOf: report, encoding: .utf8) == "mine")
    }
}
