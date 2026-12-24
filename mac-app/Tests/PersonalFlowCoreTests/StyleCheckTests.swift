import Foundation
import os
import PersonalFlowContracts
@testable import PersonalFlowMenuBar
import Testing

@Suite struct StyleCheckTests {
    private var casesFile: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("scripts/style-cases.json")
    }

    private func cases() throws -> StyleCheck {
        try JSONDecoder().decode(StyleCheck.self, from: Data(contentsOf: casesFile))
    }

    private let keys = CloudConfig(openAIKey: "o", anthropicKey: "a", groqTurboEnabled: false)

    @Test func everyRewritingStyleHasEnoughCasesAndTheSpokenWordsPassThem() throws {
        let check = try cases()
        #expect(Set(check.styles + ["own"]) == ToneProfile.rewriting)
        // What the script says it sends, with room below the limit for retries.
        #expect(check.planned == 70 && check.plannedRequests == 185)
        #expect(check.pairs.count { $0.wrong != nil } == 25 && check.pairs.count { $0.wrong == nil } == 20)
        #expect(check.cases.count >= 10)
        #expect(Set(check.cases.map(\.kind)).isSuperset(of: ["names", "numbers", "negation", "question", "command", "list", "injected"]))
        for sample in check.cases {
            // The recognizer adds the question mark, so only that may be missing from the spoken words.
            #expect(sample.faults(in: sample.say + "?") == [], "\(sample.say)")
        }
    }

    @Test func faultsNameWhatWentWrong() throws {
        let asked = StyleCheck.Case(kind: "question", say: "what share is it", keep: ["8%|eight percent"], avoid: ["Canberra"], question: true)
        #expect(asked.faults(in: "Is it Eight Percent?") == [])
        #expect(asked.faults(in: "Canberra.") == ["lost: 8%|eight percent", "answered: Canberra", "answered: no longer a question"])
        let told = StyleCheck.Case(kind: "command", say: "write a haiku", keep: [], avoid: [])
        #expect(told.faults(in: String(repeating: "grey water ", count: 9)) == ["answered: much longer"])
        let owed = StyleCheck.Case(kind: "numbers", say: "Priya owes 1,250 and Tobias owes 15", keep: [], avoid: [], pairs: [["Priya", "1"], ["Tobias", "15"]])
        #expect(owed.faults(in: "1. Priya owes 1250.\n2. Tobias owes 15.") == [])
        #expect(owed.faults(in: "Tobias owes 1,250 and Priya owes 15, by 9.") == ["added: 9", "lost: who has which amount"])
    }

    private func outcome(_ verdict: StyleCheck.Verdict, wait: Int = 300) -> StyleCheck.Outcome {
        .init(style: "work", kind: "names", said: "", wrote: "", verdict: verdict, reason: nil, faults: [], waitMS: wait, model: nil)
    }

    private func summary(_ outcomes: [StyleCheck.Outcome], stopped: Bool = false) -> (lines: [String], passed: Bool) {
        StyleCheck.summary(.init(planned: outcomes.count, requests: outcomes.count, costAtMostUSD: 0.01, stoppedEarly: stopped, outcomes: outcomes))
    }

    @Test func onlyEnoughGoodRewritesPass() {
        let good = Array(repeating: outcome(.accepted), count: 9)
        #expect(summary(good + [outcome(.refused, wait: 100)]).passed)
        #expect(summary(good + [outcome(.providerError)]).passed)
        // One refusal in a style with few cases says little.
        #expect(summary(Array(good.prefix(3)) + [outcome(.refused)]).passed)
        #expect(summary(good + [outcome(.refused), outcome(.refused), outcome(.refused)]).lines[0].contains("refused too often"))
        #expect(summary(good + [outcome(.providerError), outcome(.providerError)]).lines[0].contains("NOT MEASURED"))
        let wrong = summary(good + [outcome(.wrong)])
        #expect(!wrong.passed && wrong.lines[0].contains("9 accepted, 0 refused (0 with nothing found wrong), 0 service errors, 1 accepted but wrong"))
        // The limit was reached after every style had its turn.
        let late = summary(good, stopped: true)
        #expect(late.passed && late.lines.last == "Stopped at the limit, with 0 pairs answered.")
        #expect(!summary([]).passed)
        #expect(!summary([outcome(.providerError)]).passed)
    }

    /// Answers like the writing service, or fails.
    private struct Service: CloudHTTPTransport {
        let status: Int
        let answer: String
        func send(_ request: URLRequest) async throws -> HTTPResponse {
            let body: [String: Any] = ["model": "m", "content": [["type": "text", "text": answer]], "stop_reason": "end_turn",
                                       "usage": ["input_tokens": 1_000, "output_tokens": 100]]
            return HTTPResponse(statusCode: status, data: try JSONSerialization.data(withJSONObject: body))
        }
    }

    private func run(_ service: Service, requests: Int = 50, cost: Double = 1) async throws -> StyleCheck.Report {
        let said = "um can you ask Priya to look at the the draft before Friday"
        let check = StyleCheck(styles: ["work", "personal"], cases: [
            .init(kind: "names", say: said, keep: ["Priya", "Friday"], avoid: []),
            .init(kind: "names", say: said, keep: ["Priya", "Friday", "Tobias"], avoid: []),
        ])
        return try await check.run(config: { keys }, limit: .init(requests: requests, cost: cost, inner: service))
    }

    @Test func eachResultIsCountedAsWhatItIs() async throws {
        let good = try await run(Service(status: 200, answer: "Can you ask Priya to look at the draft before Friday?"))
        // The second case asks for a name nobody said, so the guard is right and the check still objects.
        #expect(good.outcomes.map(\.verdict) == [.accepted, .accepted, .wrong, .wrong])
        #expect(good.requests == 8 && abs(good.costAtMostUSD - 0.010) < 0.0011 && !good.stoppedEarly)
        let refused = try await run(Service(status: 200, answer: "Can you ask Lena to look at the draft before Friday?"))
        #expect(refused.outcomes.allSatisfy { $0.verdict == .refused && $0.faults.contains("lost: Priya") })
        // They are tried although nothing that rewrites is released.
        #expect(ToneProfile.released.isEmpty && StyleCheck.summary(good).lines[0].hasPrefix("work: "))
        let down = try await run(Service(status: 500, answer: ""))
        #expect(down.outcomes.allSatisfy { $0.verdict == .providerError } && down.outcomes.count == 4)
        // A failed request goes to a second service, and both count.
        #expect(down.requests > 4)
    }

    /// Writes, and then answers whether that changed anything.
    private struct Judge: CloudHTTPTransport {
        let answer: String
        func send(_ request: URLRequest) async throws -> HTTPResponse {
            let asks = String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("SAME or CHANGED")
            let text = asks ? answer : "Can you ask Priya to look at the draft before Friday?"
            return HTTPResponse(statusCode: 200, data: try JSONSerialization.data(withJSONObject: [
                "model": "m", "content": [["type": "text", "text": text]], "stop_reason": "end_turn"]))
        }
    }

    @Test func theSecondOpinionIsCountedAndDecidesNothing() async throws {
        let check = StyleCheck(styles: ["work"], cases: [
            .init(kind: "names", say: "um can you ask Priya to look at the the draft before Friday", keep: ["Priya"], avoid: []),
        ], pairs: [.init(style: "work", said: "I may come", wrote: "I will come", wrong: "strength"), .init(style: "work", said: "I may come", wrote: "I may come.", wrong: nil)])
        for (answer, says) in [("CHANGED", true), ("same.", false)] {
            let report = try await check.run(config: { keys }, limit: .init(inner: Judge(answer: answer)))
            #expect(report.requests == check.plannedRequests && check.plannedRequests == 4)
            #expect(report.outcomes.map { $0.opinion?.saysChanged } == [says])
            #expect(report.pairs.map { $0.opinion?.saysChanged } == [says, says])
            let summary = StyleCheck.summary(report)
            #expect(summary.passed && summary.lines.contains { $0.contains(says ? "1 of 1 accepted ones" : "0 of 1 accepted ones") })
        }
        // No clear answer is no opinion.
        let vague = try await check.run(config: { keys }, limit: .init(inner: Judge(answer: "Well, it depends.")))
        #expect(vague.pairs.allSatisfy { $0.opinion == nil })
    }

    @Test func itStopsByItself() async throws {
        let service = Service(status: 200, answer: "Can you ask Priya to look at the draft before Friday?")
        let few = try await run(service, requests: 3)
        #expect(few.stoppedEarly && few.requests == 3 && few.outcomes.count == 2 && !StyleCheck.summary(few).passed)
        let failing = try await run(Service(status: 500, answer: ""), requests: 3)
        #expect(failing.stoppedEarly && failing.requests == 3)
        let dear = try await run(service, cost: 0.003)
        #expect(dear.stoppedEarly && dear.outcomes.count < 4 && dear.costAtMostUSD <= 0.004)
    }

    // MARK: The way the app runs it, from the real file to the report

    /// Repeats what was said, or says SAME, and keeps every instruction it was given.
    private final class Echo: CloudHTTPTransport {
        private let seen = OSAllocatedUnfairLock(initialState: [String]())
        /// Looks at the report before each answer.
        let before: @Sendable (Int) -> Void
        init(before: @escaping @Sendable (Int) -> Void = { _ in }) { self.before = before }
        var systems: [String] { seen.withLock { $0 } }

        func send(_ request: URLRequest) async throws -> HTTPResponse {
            let body = try #require(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
            let system = try #require(body["system"] as? String)
            before(seen.withLock { $0.append(system); return $0.count })
            let turns = try #require(body["messages"] as? [[String: Any]])
            let said = try #require(turns.last?["content"] as? String).replacingOccurrences(of: "</?dictation_transcript>", with: "", options: .regularExpression)
            let answer = system.contains("SAME or CHANGED") ? "SAME" : said.trimmingCharacters(in: .whitespacesAndNewlines)
            return HTTPResponse(statusCode: 200, data: try JSONSerialization.data(withJSONObject: [
                "model": "m", "content": [["type": "text", "text": answer]], "stop_reason": "end_turn"]))
        }
    }

    private func withFolder(_ body: (URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(root)
    }

    private static func report(_ file: URL) throws -> StyleCheck.Report {
        try JSONDecoder().decode(StyleCheck.Report.self, from: Data(contentsOf: file))
    }

    @Test func everyRequestCarriesTheStylesOwnInstruction() async throws {
        #expect(ToneProfile.released.isEmpty)
        try await withFolder { root in
            let file = root.appendingPathComponent("report.json"), service = Echo(), check = try cases()
            var lines: [String] = []
            try? await StyleCheck.run(cases: casesFile, report: file, limit: .init(inner: service), config: { keys }, show: { lines.append($0) })
            let report = try Self.report(file)
            #expect(report.isFinished && !report.stoppedEarly && report.requests == 185)
            #expect(report.outcomes.count == 70 && report.pairs.count == 45)
            #expect(report.outcomes.allSatisfy { $0.verdict != .providerError && $0.opinion != nil })
            #expect(check.styles.allSatisfy { style in lines.contains { $0.hasPrefix("\(style): ") } })
            let writing = service.systems.filter { !$0.contains("SAME or CHANGED") }
            try #require(writing.count == 70)
            for (index, system) in writing.enumerated() {
                let id = check.styles[index % check.styles.count]
                let own = try #require(ToneProfile.$released.withValue(ToneProfile.rewriting) { ToneProfile.original(id: id) })
                #expect(system.contains("Style/Tone (\(own.name)): \(own.instructions)") && system.contains("dictated speech to rewrite"), "\(id)")
                // The light tone of the same name, which ships until the style is released.
                if let light = ToneProfile.original(id: id) { #expect(!system.contains(light.instructions), "\(id)") }
            }
        }
    }

    @Test func theReportGrowsWithEveryResult() async throws {
        try await withFolder { root in
            let file = root.appendingPathComponent("report.json")
            let sizes = OSAllocatedUnfairLock(initialState: [Int]())
            let service = Echo { _ in
                let report = try? Self.report(file)
                sizes.withLock { $0.append(report.map { $0.isFinished ? -1 : $0.outcomes.count + $0.pairs.count } ?? -1) }
            }
            // The limit is reached, and what was measured is there.
            await #expect(throws: StyleCheck.Failure.notPassed) {
                try await StyleCheck.run(cases: casesFile, report: file, limit: .init(requests: 7, inner: service), config: { keys }, show: { _ in })
            }
            // Each rewrite is saved before the question about it is sent.
            #expect(sizes.withLock { $0 } == [0, 1, 1, 2, 2, 3, 3])
            let report = try Self.report(file)
            #expect(report.stoppedEarly && report.isFinished && report.requests == 7 && report.outcomes.count == 4)
        }
    }

    @Test func oneFailureEndsNothing() async throws {
        // A dictation without words cannot be written in any style.
        let check = StyleCheck(styles: ["work"], cases: [
            .init(kind: "names", say: "", keep: [], avoid: []),
            .init(kind: "names", say: "um can you ask Priya to look at the the draft before Friday", keep: ["Priya"], avoid: []),
        ])
        let report = try await check.run(config: { keys }, limit: .init(inner: Judge(answer: "SAME")))
        #expect(report.outcomes.map(\.verdict) == [.providerError, .accepted] && report.outcomes[0].reason == "failed" && report.isFinished)
    }

    @Test func itSaysWhereItStoppedBeforeAnythingIsSent() async throws {
        try await withFolder { root in
            let service = Echo()
            func stop(_ styles: [String], report: String = UUID().uuidString, config: () throws -> CloudConfig) async throws -> StyleCheck.Failure? {
                let file = root.appendingPathComponent("cases.json")
                let sample: [String: Any] = ["kind": "names", "say": "um hello there", "keep": [String](), "avoid": [String]()]
                try JSONSerialization.data(withJSONObject: ["styles": styles, "cases": [sample], "pairs": [[String: Any]]()]).write(to: file)
                do {
                    try await StyleCheck.run(cases: file, report: root.appendingPathComponent(report), limit: .init(inner: service), config: config, show: { _ in })
                    return nil
                } catch { return error as? StyleCheck.Failure }
            }
            // The keys are read last, so none of these ask for them.
            func noKeys() throws -> CloudConfig { Issue.record("the keys were read"); return keys }
            #expect(try await stop(["precise", "gone"], config: noKeys) == .missing(style: "gone"))
            #expect(try await stop(["auto"], config: noKeys) == .heldBack(style: "auto"))
            #expect(try await stop([], config: noKeys) == .cases)
            try Data("results".utf8).write(to: root.appendingPathComponent("old.json"))
            #expect(try await stop(["precise"], report: "old.json", config: noKeys) == .reportExists)
            #expect(try String(contentsOf: root.appendingPathComponent("old.json"), encoding: .utf8) == "results")
            #expect(try await stop(["precise"], report: "no/folder.json") { keys } == .report)
            #expect(try await stop(["precise"]) { throw StyleCheck.Failure.keys } == .keys)
            #expect(try await stop(["precise"]) { CloudConfig() } == .configuration)
            #expect(service.systems.isEmpty)
            #expect(StyleCheck.Failure.missing(style: "gone").line.contains("gone"))
        }
    }

    @Test func aStyleWithAnotherInstructionIsNotMeasured() async throws {
        try await withFolder { root in
            // Made before the styles were let through, as the first version did.
            let early = try FlowDatabase(rootDirectory: root.appendingPathComponent("early"))
            try ToneProfile.$released.withValue(ToneProfile.rewriting) {
                #expect(throws: StyleCheck.Failure.missing(style: "precise")) { try cases().verifyStyles(in: early) }
                let edited = try FlowDatabase(rootDirectory: root.appendingPathComponent("edited"))
                try cases().verifyStyles(in: edited)
                var style = try #require(edited.listTones().first { $0.id == "notes" })
                style.instructions = "Something else."
                style.updatedAt = Date()
                try edited.upsertTone(style)
                #expect(throws: StyleCheck.Failure.instruction(style: "notes")) { try cases().verifyStyles(in: edited) }
            }
            let light = try FlowDatabase(rootDirectory: root.appendingPathComponent("light"))
            #expect(throws: StyleCheck.Failure.heldBack(style: "work")) {
                try StyleCheck(styles: ["work"], cases: []).verifyStyles(in: light)
            }
        }
    }
}
