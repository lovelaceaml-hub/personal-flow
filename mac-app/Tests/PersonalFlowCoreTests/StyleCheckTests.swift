import Foundation
import PersonalFlowContracts
@testable import PersonalFlowMenuBar
import Testing

@Suite struct StyleCheckTests {
    private func cases() throws -> StyleCheck {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try JSONDecoder().decode(StyleCheck.self, from: Data(contentsOf: root.appendingPathComponent("scripts/style-cases.json")))
    }

    @Test func everyRewritingStyleHasEnoughCasesAndTheSpokenWordsPassThem() throws {
        let check = try cases()
        let shown = ToneProfile.builtInDefaults.filter { $0.isForSpeaking && $0.allowedFreedom != .exact }.map(\.id)
        #expect(Set(check.styles) == Set(shown))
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
        #expect(summary(good + [outcome(.refused), outcome(.refused), outcome(.refused)]).lines[0].contains("refused too often"))
        #expect(summary(good + [outcome(.providerError), outcome(.providerError)]).lines[0].contains("NOT MEASURED"))
        let wrong = summary(good + [outcome(.wrong)])
        #expect(!wrong.passed && wrong.lines[0].contains("9 accepted, 0 refused, 0 service errors, 1 accepted but wrong"))
        #expect(!summary(good, stopped: true).passed)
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
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let said = "um can you ask Priya to look at the the draft before Friday"
        let check = StyleCheck(styles: ["work", "personal"], cases: [
            .init(kind: "names", say: said, keep: ["Priya", "Friday"], avoid: []),
            .init(kind: "names", say: said, keep: ["Priya", "Friday", "Tobias"], avoid: []),
        ])
        return try await check.run(database: FlowDatabase(rootDirectory: root),
                                   config: CloudConfig(openAIKey: "o", anthropicKey: "a", groqTurboEnabled: false),
                                   limit: .init(requests: requests, cost: cost, inner: service))
    }

    @Test func eachResultIsCountedAsWhatItIs() async throws {
        let good = try await run(Service(status: 200, answer: "Can you ask Priya to look at the draft before Friday?"))
        // The second case asks for a name nobody said, so the guard is right and the check still objects.
        #expect(good.outcomes.map(\.verdict) == [.accepted, .accepted, .wrong, .wrong])
        #expect(good.requests == 4 && abs(good.costAtMostUSD - 0.005) < 0.0011 && !good.stoppedEarly)
        let refused = try await run(Service(status: 200, answer: "Can you ask Lena to look at the draft before Friday?"))
        #expect(refused.outcomes.allSatisfy { $0.verdict == .refused })
        let down = try await run(Service(status: 500, answer: ""))
        #expect(down.outcomes.allSatisfy { $0.verdict == .providerError } && down.outcomes.count == 4)
        // A failed request goes to a second service, and both count.
        #expect(down.requests > 4)
    }

    @Test func itStopsByItself() async throws {
        let service = Service(status: 200, answer: "Can you ask Priya to look at the draft before Friday?")
        let few = try await run(service, requests: 3)
        #expect(few.stoppedEarly && few.requests == 3 && few.outcomes.count == 3 && !StyleCheck.summary(few).passed)
        let failing = try await run(Service(status: 500, answer: ""), requests: 3)
        #expect(failing.stoppedEarly && failing.requests == 3)
        let dear = try await run(service, cost: 0.003)
        #expect(dear.stoppedEarly && dear.outcomes.count < 4 && dear.costAtMostUSD <= 0.004)
    }
}
