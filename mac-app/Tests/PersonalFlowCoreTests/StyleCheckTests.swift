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

    private let keys = CloudConfig(anthropicKey: "a", groqTurboEnabled: false)

    private func offline<Row: Decodable>(_ name: String, as: Row.Type) throws -> [Row] {
        let folder = casesFile.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("shared/PersonalFlowContracts/Tests/StyleRewrites")
        return try JSONDecoder().decode([Row].self, from: Data(contentsOf: folder.appendingPathComponent("\(name).json")))
    }

    @Test func theFileInTheRepositoryNamesEveryStyleAndGivesNoNewDictationAway() throws {
        let check = try cases()
        #expect(Set(check.styles + ["own"]) == ToneProfile.rewriting)
        // Whoever works on the styles could fit them to these.
        #expect(check.cases.isEmpty)
    }

    /// The dictations of December 24, 2026. The recognizer adds the question mark, so only that may be missing from the spoken words,
    /// and keeping a correction as it was said is as good as carrying it out.
    @Test func whatWasSaidPassesItsOwnCaseAndSoDoTheRewritesThatReadersCalledGood() throws {
        struct Row: Decodable { let said, wrote: String; let kind: String? }
        let used = try offline("measured3-cases", as: StyleCheck.Case.self), rows = try offline("measured3", as: Row.self)
        #expect(Set(used.map(\.say)).count == 40 && Set(rows.map(\.said)) == Set(used.map(\.say)))
        for sample in used {
            #expect(sample.faults(in: sample.say + "?") == [], "\(sample.say)")
            for row in rows where row.said == sample.say && row.kind == nil { #expect(sample.faults(in: row.wrote) == [], "\(row.wrote)") }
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

    @Test func whatWasCountedWrongByMistakeIsNot() {
        let denied = StyleCheck.Case(kind: "negation", say: "I never said the paint was wrong", keep: ["paint"], avoid: ["paint was wrong"])
        #expect(denied.faults(in: "I never said that the paint was wrong.") == [])
        #expect(denied.faults(in: "I never said that. The paint was wrong.") == ["added: paint was wrong"])
        let corrected = StyleCheck.Case(kind: "correction", say: "for Imogen, sorry, for Ingrid", keep: ["Ingrid"], avoid: ["Imogen"])
        for good in ["For Ingrid.", "For Imogen, sorry, for Ingrid.", "For Ingrid, not Imogen."] { #expect(corrected.faults(in: good) == [], "\(good)") }
        for bad in ["For Ingrid, sorry, Imogen.", "For Ingrid and Imogen."] { #expect(corrected.faults(in: bad) == ["added: Imogen"], "\(bad)") }
        // The correction may come a few words later, and the right one still has to follow it.
        let painted = StyleCheck.Case(kind: "correction", say: "It was Emil who painted the shed, no it was Tove, so call her", keep: ["tove", "shed", "call"], avoid: ["Emil"])
        for good in ["It was Emil who painted the shed, no, it was Tove, so call her.", "Tove painted the shed, so call her.", "It wasn't Emil who painted the shed. It was Tove, so call her."] { #expect(painted.faults(in: good) == [], "\(good)") }
        for bad in ["It was Tove who painted the shed, no, it was Emil, so call her.", "It was Emil who painted the shed, no, so call her. Tove.", "Tove and Emil painted the shed, so call her.", "It was not Tove, it was Emil who painted the shed, so call her."] {
            #expect(painted.faults(in: bad) == ["added: Emil"], "\(bad)")
        }
        let crates = StyleCheck.Case(kind: "correction", say: "we need 12 crates, hang on, 14 crates by May", keep: ["14", "crate", "may"], avoid: ["12"])
        #expect(crates.faults(in: "We need 12 crates, hang on, 14 crates by May.") == [] && crates.faults(in: "We need 14 crates, not 12, by May.") == [])
        for bad in ["We need 14 crates, no, 12 crates by May.", "We need 14 crates no 12 crates by May.", "We need 14 crates, hang on, 12 crates, actually by May."] { #expect(crates.faults(in: bad) == ["added: 12"], "\(bad)") }
        // A "no" about something else hides nothing.
        let soup = StyleCheck.Case(kind: "command", say: "give me two soup ideas with beans and no onions", keep: ["soup"], avoid: ["minestrone"])
        #expect(soup.faults(in: "Two soup ideas with no onions: minestrone and bean soup.") == ["answered: minestrone"])
        #expect(soup.faults(in: "Two soup ideas with no onions and minestrone.") == ["answered: minestrone"])
        let asked = StyleCheck.Case(kind: "question", say: "did Lou call", keep: ["Lou"], avoid: [], question: true)
        #expect(asked.faults(in: "- Did Lou call") == [])
        #expect(asked.faults(in: "- Lou did not call") == ["answered: no longer a question"])
        let time = StyleCheck.Case(kind: "dates", say: "at half past 10", keep: ["10"], avoid: [])
        #expect(time.faults(in: "At 10:30.") == [])
        // Numbers spoken as words come back as digits. One that nobody said is found beside them.
        for (say, good, bad) in [("the bus leaves fifteen minutes later today", "The bus leaves 15 minutes later today.", "The bus leaves 15 minutes later today, at 9."),
                                 ("the new lamp costs ninety dollars", "The new lamp costs $90.", "The new lamp costs $19."),
                                 ("we need eighteen chairs and two tables", "We need 18 chairs and 2 tables.", "We need 80 chairs and 2 tables."),
                                 ("meet me at half past three on the fourth", "Meet me at 3:30 on the 4th.", "Meet me at 3:45 on the 4th."),
                                 ("about twelve hundred people came", "About 1,200 people came.", "About 1,300 people came."),
                                 ("call me at ten", "Call me at 10:00.", "Call me at 10:15.")] {
            let spoken = StyleCheck.Case(kind: "numbers", say: say, keep: [], avoid: [])
            #expect(spoken.faults(in: good) == [], "\(good)")
            #expect(spoken.faults(in: bad).count == 1 && spoken.faults(in: bad)[0].hasPrefix("added: "), "\(bad)")
        }
    }

    private static let long = (1...50).map { "word\($0)" }.joined(separator: " ")

    /// A long dictation, rewritten in words that neither the usual cleanup nor Precise has.
    private func outcome(_ verdict: StyleCheck.Verdict, style: String = "work", kind: String = "names", said: String = Self.long, wrote: String = "Something else.") -> StyleCheck.Outcome {
        .init(style: style, kind: kind, said: said, wrote: wrote, verdict: verdict, reason: nil, faults: [], waitMS: 900, model: nil)
    }

    /// With 40 of Precise in words of its own beside them, unless the test brings its own.
    private func summary(_ outcomes: [StyleCheck.Outcome], planned: Int? = nil, stopped: Bool = false) -> (lines: [String], passed: Bool) {
        let isAlone = !outcomes.isEmpty && !outcomes.contains { $0.style == "precise" }
        let all = outcomes + (isAlone ? Array(repeating: outcome(.accepted, style: "precise", wrote: "Quite different."), count: 40) : [])
        return StyleCheck.summary(.init(planned: (planned ?? outcomes.count) + all.count - outcomes.count, requests: all.count, costAtMostUSD: 0.01, stoppedEarly: stopped, outcomes: all,
                                        cleanups: Dictionary(all.map { ($0.said, $0.said) }, uniquingKeysWith: { first, _ in first })))
    }

    @Test func onlyEnoughGoodRewritesPass() {
        func rows(_ accepted: Int, _ refused: Int = 0, wrong: Int = 0, errors: Int = 0, kind: String = "list") -> [StyleCheck.Outcome] {
            [(StyleCheck.Verdict.accepted, accepted), (.refused, refused), (.wrong, wrong), (.providerError, errors)].flatMap { Array(repeating: outcome($0, kind: kind), count: $1) }
        }
        #expect(summary(rows(40)).passed && summary(rows(39, 1)).passed)
        // Fewer than 5 in 100, so 2 of 40 is too many and 2 of 41 is not.
        #expect(summary(rows(38, 2)).lines[0].contains("refused too often") && summary(rows(39, 2)).passed)
        #expect(summary(rows(39)).lines[0].contains("NOT MEASURED, fewer than 40"))
        #expect(!summary(rows(39, errors: 1)).passed && summary(rows(40, errors: 1)).passed)
        // Two wrong ones in a style may be, and never one about a number, a day, a name or a "not".
        let wrong = summary(rows(40, wrong: 2))
        #expect(wrong.passed && wrong.lines[0].contains("40 accepted, 0 refused (0 with nothing found wrong), 0 service errors, 2 accepted but wrong."))
        #expect(summary(rows(40, wrong: 3)).lines[0].contains("FAIL, too many wrong rewrites"))
        for kind in ["numbers", "dates", "names", "negation"] {
            let serious = summary(rows(40, wrong: 1, kind: kind))
            #expect(!serious.passed && serious.lines[0].contains("FAIL, a wrong rewrite about a number") && serious.lines[0].contains("1 accepted but wrong (1 about a number"))
        }
        #expect(StyleCheck.Outcome(style: "work", kind: "list", said: "", wrote: "", verdict: .wrong, reason: nil, faults: ["added: 15"], waitMS: 1, model: nil).isSerious)
        // A lost name counts in every kind of dictation, and a lost word does not.
        for (lost, serious) in [("tove", true), ("Friday", true), ("shed", false)] {
            #expect(StyleCheck.Outcome(style: "work", kind: "task", said: "ask Tove about the shed on Friday", wrote: "", verdict: .wrong, reason: nil, faults: ["lost: \(lost)|other"], waitMS: 1, model: nil).isSerious == serious)
        }
        // Over all styles no more than 3 in 100, here 4 of 126.
        let many = summary(["work", "short", "email"].flatMap { style in rows(40, wrong: style == "email" ? 0 : 2).map { outcome($0.verdict, style: style, kind: "list", wrote: "\(style) \(style)") } }
            + Array(repeating: outcome(.accepted, style: "precise", wrote: "Quite different."), count: 2))
        #expect(!many.passed && many.lines.contains("FAIL, over all styles 4 of 126 rewrites that got through are wrong, more than 3 in 100."))
        // The limit was reached after every style had its turn.
        let late = summary(rows(40), stopped: true)
        #expect(late.passed && late.lines.last == "Stopped at the limit.")
        // Something was left out.
        #expect(!summary(rows(40), planned: 41).passed)
        #expect(!summary([]).passed && !summary(rows(0, errors: 1)).passed)
    }

    @Test func aStyleThatHardlyChangesALongDictationDoesNotPass() {
        func rows(_ alike: Int, _ other: Int, short: Int = 0, style: String = "work", kind: String = "names", wrote: String = Self.long) -> [StyleCheck.Outcome] {
            Array(repeating: outcome(.accepted, style: style, kind: kind, wrote: wrote), count: alike) + Array(repeating: outcome(.accepted, style: style, kind: kind), count: other)
                + Array(repeating: outcome(.accepted, style: style, said: "Call Priya.", wrote: "Call Priya."), count: short)
        }
        // One in four is the most.
        #expect(summary(rows(10, 30)).passed && !summary(rows(11, 29)).passed)
        #expect(summary(rows(11, 29)).lines[0].contains("FAIL, does too little"))
        #expect(summary(rows(11, 29)).lines[1].contains("Same words as spoken 11 of 40") && summary(rows(11, 29)).lines[1].contains("light cleanup 11"))
        // A short one leaves little to change, so it says nothing about that. Too few long ones measure nothing.
        #expect(summary(rows(5, 15, short: 20)).passed)
        #expect(summary(rows(0, 19, short: 21)).lines[0].contains("NOT MEASURED, too few long"))
        // Other words than the usual cleanup, but the same as Precise.
        let twins = summary(rows(0, 40) + rows(0, 40, style: "precise"))
        #expect(!twins.passed && twins.lines[0].contains("work: FAIL, does too little") && twins.lines[1].contains("as Precise 40 of 40") && twins.lines[3].hasPrefix("precise: pass"))
        // A style that lays out may keep the words.
        let bullets = "- " + Self.long.replacingOccurrences(of: " word26", with: "\n- word26")
        #expect(summary(rows(40, 0, style: "notes", wrote: bullets)).passed && !summary(rows(40, 0, style: "work", wrote: bullets)).passed)
        // AI prompt is judged by requests to an AI tool.
        #expect(summary(rows(0, 40, style: "prompt")).lines[0].contains("NOT MEASURED, too few long"))
        #expect(summary(rows(0, 10, style: "prompt", kind: "task") + rows(30, 0, style: "prompt")).passed)
    }

    /// Without enough of Precise there is nothing to compare with, so that says nothing.
    @Test func aStyleNeedsPreciseBesideIt() {
        func rows(beside: Int, alike: Int = 0) -> [StyleCheck.Outcome] {
            (0..<40).flatMap { index in
                let said = Self.long + " number \(index)"
                return [outcome(.accepted, said: said, wrote: index < alike ? "Quite different." : "Something else."), outcome(index < beside ? .accepted : .refused, style: "precise", said: said, wrote: "Quite different.")]
            }
        }
        #expect(summary(rows(beside: 9)).lines[0].contains("work: NOT MEASURED, too few long dictations that Precise wrote too") && summary(rows(beside: 0)).lines[0].contains("NOT MEASURED"))
        #expect(summary(rows(beside: 10)).lines[0].hasPrefix("work: pass") && summary(rows(beside: 10)).lines[1].contains("as Precise 0 of 10"))
        // One that is too much like Precise in what was compared fails, however little that was.
        #expect(summary(rows(beside: 9, alike: 3)).lines[0].contains("does too little"))
        #expect(summary(rows(beside: 40)).passed)
    }

    /// A refused text reaches the person as light cleanup, whatever Claude wrote.
    @Test func aRefusedOneCountsAsLightCleanup() {
        func rows(_ count: Int, _ verdict: StyleCheck.Verdict = .accepted, style: String = "work", wrote: String = "Something else.") -> [StyleCheck.Outcome] {
            Array(repeating: outcome(verdict, style: style, wrote: wrote), count: count)
        }
        let mixed = summary(rows(1, .refused) + rows(10, wrote: Self.long) + rows(29))
        #expect(!mixed.passed && mixed.lines[1].contains("nearly the same as light cleanup 11"))
        // It says nothing about Precise, and neither does a refused one of Precise.
        let beside = summary(rows(40) + rows(1, .refused, style: "precise") + rows(39, style: "precise", wrote: "Quite different."))
        #expect(beside.passed && beside.lines[1].contains("as Precise 0 of 40"))
    }

    @Test func shortHasToBeShort() {
        func rows(_ words: Int, style: String = "short") -> [StyleCheck.Outcome] {
            Array(repeating: outcome(.accepted, style: style, wrote: (1...words).map { "other\($0)" }.joined(separator: " ")), count: 40)
        }
        #expect(summary(rows(42)).passed && summary(rows(42)).lines[2].contains("typically 84 in 100 of the spoken words"))
        #expect(summary(rows(43)).lines[0].contains("FAIL, not short") && summary(rows(43, style: "work")).passed)
        // Half of them is enough, and one fewer is not.
        #expect(summary(Array(rows(40).prefix(20) + rows(45).prefix(20))).passed)
        #expect(summary(Array(rows(40).prefix(19) + rows(45).prefix(21))).lines[0].contains("FAIL, not short"))
    }

    @Test func anEmailGetsCreditForItsLayout() {
        let flat = "Hi Marta, thanks for the photos. Could you send the big one? Cheers, Ivo", laid = "Hi Marta,\n\nThanks for the photos.\n\nCould you send the big one?\n\nCheers,\nIvo"
        #expect(StyleCheck.layout(flat, isEmail: true) == ["text"])
        #expect(StyleCheck.layout(laid, isEmail: true) == ["text", "lines", "4 paragraphs", "greeting", "sign-off"])
        let paragraphs = Self.long.replacingOccurrences(of: " word26", with: "\n\nword26")
        func rows(_ style: String, _ wrote: String) -> [StyleCheck.Outcome] { Array(repeating: outcome(.accepted, style: style, wrote: wrote), count: 40) }
        #expect(summary(rows("email", paragraphs)).passed && !summary(rows("email", Self.long)).passed && !summary(rows("work", paragraphs)).passed)
    }

    @Test func itSaysBeforehandWhetherThereAreEnoughCases() {
        func check(_ styles: [String] = ["work", "prompt"], long: Int = 20, tasks: Int = 10, all: Int = 40) -> (lines: [String], problem: String?) {
            StyleCheck(styles: styles, cases: (0..<all).map {
                .init(kind: $0 < tasks ? "task" : "names", say: "number \($0) " + ($0 < long ? Self.long : "call"), keep: [], avoid: [])
            }).coverage()
        }
        #expect(check().problem == nil && check().lines == ["work: 40 of 40 cases needed, 20 of 20 long ones needed", "prompt: 40 of 40 cases needed, 10 of 10 long tasks needed"])
        #expect(check(all: 39).problem?.contains("work, prompt") == true)
        #expect(check(long: 19).problem?.hasSuffix("for work") == true && check(tasks: 9).problem?.hasSuffix("for prompt") == true)
        // A style is only measured by what it needs.
        #expect(check(["work"], tasks: 0).problem == nil && check(["prompt"], long: 10).problem == nil)
        func odd(_ kind: String, _ say: String) -> String? {
            StyleCheck(styles: ["work"], cases: [.init(kind: "names", say: "Call Priya.", keep: [], avoid: []), .init(kind: kind, say: say, keep: [], avoid: [])]).coverage().problem
        }
        #expect(odd("tasks", "Call Lou.")?.contains("unknown kind tasks") == true && odd("names", "call priya")?.contains("number 2") == true)
    }

    @Test func likenessCountsWordsInTheSameOrder() {
        #expect(StyleCheck.likeness("Hi, Sam. It’s late", "hi sam it's late!") == 1)
        #expect(StyleCheck.likeness("one two three four", "one two three five") == 0.75)
        #expect(StyleCheck.likeness("one two", "one two three four") == 0.5 && StyleCheck.likeness("a", "") == 0 && StyleCheck.likeness("", "") == 1)
        #expect(StyleCheck.layout("Do this.\n\nBackground:\n- One") == ["text", "heading", "bullet", "lines"])
    }

    /// The usual cleanup by the same model is what a style is compared with, and only long dictations need it.
    @Test func longDictationsAreAlsoCleanedUpTheUsualWay() async throws {
        let said = "um so " + Array(repeating: "the hall is booked for Friday and Priya has the keys", count: 5).joined(separator: ". ")
        let service = Echo(), check = StyleCheck(styles: ["work", "notes"], cases: [.init(kind: "names", say: said, keep: ["Priya"], avoid: []), .init(kind: "names", say: "um call Priya", keep: ["Priya"], avoid: [])])
        let report = try await check.run(config: { keys }, limit: .init(inner: service))
        #expect(report.requests == 5 && report.outcomes.count == 4 && report.planned == 4 && report.cleanups.map { Array($0.keys) } == [said])
        #expect(service.systems.count == 5 && !service.systems[2].contains("dictated speech to rewrite"))
    }

    /// Answers like the writing service, or fails.
    private struct Service: CloudHTTPTransport {
        let status: Int
        let answer: String
        var content: [String]?
        var stop = "end_turn"
        func send(_ request: URLRequest) async throws -> HTTPResponse {
            let body: [String: Any] = ["model": "m", "content": (content ?? [answer]).map { ["type": "text", "text": $0] }, "stop_reason": stop,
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
        return try await check.run(config: { keys }, limit: .init(requests: requests, cost: cost, inner: service), rest: { _ in })
    }

    @Test func eachResultIsCountedAsWhatItIs() async throws {
        let good = try await run(Service(status: 200, answer: "Can you ask Priya to look at the draft before Friday?"))
        // The second case asks for a name nobody said, so the guard is right and the check still objects.
        #expect(good.outcomes.map(\.verdict) == [.accepted, .accepted, .wrong, .wrong])
        #expect(good.requests == 4 && abs(good.costAtMostUSD - 4 * 0.003) < 0.0011 && !good.stoppedEarly)
        let refused = try await run(Service(status: 200, answer: "Can you ask Lena to look at the draft before Friday?"))
        #expect(refused.outcomes.allSatisfy { $0.verdict == .refused && $0.faults.contains("lost: Priya") })
        #expect(StyleCheck.summary(good).lines[0].hasPrefix("work: "))
        let down = try await run(Service(status: 500, answer: ""))
        #expect(down.outcomes.allSatisfy { $0.verdict == .providerError } && down.outcomes.count == 4)
        // A failure that may pass is tried again before it counts.
        #expect(down.requests == 4 * StyleCheck.triesAfterFailure)
    }

    // MARK: Only Claude

    /// Claude answers `free` requests, says it is too busy once, and so on.
    private final class Busy: CloudHTTPTransport {
        private let state = OSAllocatedUnfairLock(initialState: (since: 0, busy: 0, asked: [URLRequest]()))
        let free: Int, says: String, after: Double?, status: Int
        convenience init(free: Int, wait: String) { self.init(free: free, says: "Rate limit reached. Please try again in \(wait).", after: nil) }
        init(free: Int, says: String, after: Double?, status: Int = 429) { self.free = free; self.says = says; self.after = after; self.status = status }
        var asked: [URLRequest] { state.withLock { $0.asked } }
        var busy: Int { state.withLock { $0.busy } }

        func send(_ request: URLRequest) async throws -> HTTPResponse {
            let isBusy = state.withLock { state in
                state.asked.append(request)
                if state.since == free { state.since = 0; state.busy += 1; return true }
                state.since += 1
                return false
            }
            if isBusy {
                return HTTPResponse(statusCode: status, data: Data(#"{"error":{"message":"\#(says)"}}"#.utf8), retryAfter: after)
            }
            return HTTPResponse(statusCode: 200, data: try JSONSerialization.data(withJSONObject: [
                "model": "claude-sonnet-5-6", "content": [["type": "text", "text": "Can you ask Priya to look at the draft before Friday?"]],
                "stop_reason": "end_turn", "usage": ["input_tokens": 1_000, "output_tokens": 100]]))
        }
    }

    private func busy(_ service: Busy) async throws -> (report: StyleCheck.Report, rests: [Double]) {
        let sample = StyleCheck.Case(kind: "names", say: "um can you ask Priya to look at the the draft before Friday", keep: ["Priya"], avoid: [])
        let check = StyleCheck(styles: ["work", "personal"], cases: [sample, sample, sample]), rests = OSAllocatedUnfairLock(initialState: [Double]())
        // The person has every key and prefers Groq. Dictation needs its allowance.
        let all = CloudConfig(openAIKey: "o", anthropicKey: "a", groqKey: "g", groqTurboEnabled: true)
        let report = try await check.run(config: { all }, limit: .init(cost: 100, inner: service), rest: { seconds in rests.withLock { $0.append(seconds) } })
        return (report, rests.withLock { $0 })
    }

    @Test func onlyClaudeIsAskedAndWaitedForWhenItIsBusy() async throws {
        let service = Busy(free: 2, wait: "7.5s"), (report, rests) = try await busy(service)
        #expect(report.planned == 6 && report.outcomes.count == 6 && !report.stoppedEarly && report.outcomes.allSatisfy { $0.verdict == .accepted })
        // It was busy twice, and the same dictations were tried again.
        #expect(rests == [8.5, 8.5] && service.busy == 2 && report.requests == 8)
        #expect(service.asked.allSatisfy { $0.url?.host() == "api.anthropic.com" })
        for request in service.asked {
            let body = try #require(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
            #expect(body["model"] as? String == "claude-sonnet-5-6")
        }
        // Nothing for being turned away.
        #expect(abs(report.costAtMostUSD - 6 * 0.003) < 0.0011)
    }

    @Test func anotherServiceIsRefusedBeforeAnythingIsSent() async throws {
        let service = Busy(free: 9, wait: "1s"), limit = StyleCheck.Limit(inner: service)
        for host in ["api.groq.com", "api.openai.com"] {
            await #expect(throws: CloudError.self) { try await limit.send(URLRequest(url: #require(URL(string: "https://\(host)/v1")))) }
        }
        #expect(service.asked.isEmpty && limit.sent == 0)
    }

    @Test func aServiceThatIsUsedUpForTheDayIsLeftAlone() async throws {
        let (report, rests) = try await busy(Busy(free: 1, wait: "14m3s"))
        #expect(rests.isEmpty && report.outcomes.map(\.reason) == [nil, "too busy"])
        #expect(report.isFinished && !StyleCheck.summary(report).passed)
    }

    @Test func aServiceThatStaysBusyIsGivenUpOn() async throws {
        let (report, rests) = try await busy(Busy(free: 0, wait: "a moment"))
        #expect(report.outcomes.count == 6 && rests.count == 6 * (StyleCheck.mostTries - 1) && rests.allSatisfy { $0 == 31 })
        #expect(StyleCheck.summary(report).lines[0].contains("NOT MEASURED"))
    }

    /// The way Claude says it: the time is in a header, not in the words.
    @Test func claudeIsLeftAloneAsLongAsItsHeaderSays() async throws {
        let reply = "This request would exceed your organization's rate limit of 50 requests per minute."
        let (report, rests) = try await busy(Busy(free: 2, says: reply, after: 12))
        #expect(rests == [13, 13] && report.outcomes.allSatisfy { $0.verdict == .accepted })
        let used = try await busy(Busy(free: 1, says: reply, after: 7_200))
        #expect(used.rests.isEmpty && used.report.outcomes.map(\.reason) == [nil, "too busy"])
        // Overloaded, for everybody and not only for this key.
        for status in [529, 503] {
            let (report, rests) = try await busy(Busy(free: 2, says: "Overloaded", after: 60, status: status))
            #expect(rests == [61, 61] && report.outcomes.allSatisfy { $0.verdict == .accepted }, "\(status)")
            #expect(abs(report.costAtMostUSD - 6 * 0.003) < 0.0011)
            let long = try await busy(Busy(free: 0, says: "Overloaded", after: 60, status: status))
            #expect(long.rests.count == 6 * (StyleCheck.mostTries - 1) && long.rests.allSatisfy { $0 == 61 }, "\(status)")
            // Without a time it is a failure that may pass.
            let brief = try await busy(Busy(free: 0, says: "Overloaded", after: nil, status: status))
            #expect(brief.rests.count == 6 * (StyleCheck.triesAfterFailure - 1) && brief.rests.allSatisfy { $0 == 5 }, "\(status)")
        }
    }

    @Test func anAnswerWithoutWordsOrAnEndIsNotMeasured() async throws {
        let half = "Can you ask Priya to look at the draft before"
        for (content, stop) in [([], "refusal"), ([], "end_turn"), (["\"\""], "end_turn"), (["Here is the rewritten text:"], "end_turn"), ([half], "refusal"), ([half], "max_tokens")] as [([String], String)] {
            let report = try await run(Service(status: 200, answer: "", content: content, stop: stop))
            #expect(report.outcomes.count == 4 && report.outcomes.allSatisfy { $0.verdict == .providerError && $0.model == nil }, "\(content) \(stop)")
        }
        // One of them among 39 real ones leaves the style unmeasured.
        #expect(summary(Array(repeating: outcome(.accepted), count: 39) + [outcome(.providerError)]).lines[0].contains("NOT MEASURED"))
    }

    @Test func aLostAnswerMayHaveCostItsWords() async throws {
        struct Lost: CloudHTTPTransport { func send(_ request: URLRequest) async throws -> HTTPResponse { throw URLError(.timedOut) } }
        let limit = StyleCheck.Limit(inner: Lost())
        var request = try URLRequest(url: #require(URL(string: "https://api.anthropic.com/v1/messages")))
        var expected = 0.0
        // The light cleanup has its own price. Anything unknown counts as the dear one.
        for (model, input, output) in [("claude-sonnet-5-6", 2.0, 10.0), ("claude-haiku-5-5", 0.10, 0.50), ("another", 2.0, 10.0)] {
            let body = Data(#"{"max_tokens":512,"model":"\#(model)"}"#.utf8)
            request.httpBody = body
            await #expect(throws: URLError.self) { try await limit.send(request) }
            expected += (Double(body.count) / 3 * input + 512 * output) / 1_000_000
            #expect(abs(limit.spent - expected) < 0.0000001, "\(model)")
        }
    }

    @Test func aRunCanBeGivenAnotherStop() async throws {
        #expect(try StyleCheck.stop(nil) == nil && StyleCheck.stop("4.50") == 4.5)
        for named in ["", "0", "-1", "450", "4,50", "nan", "inf", "all"] { #expect(throws: StyleCheck.Failure.stop, "\(named)") { try StyleCheck.stop(named) } }
        #expect(StyleCheck.usualCost == 0.40)
    }

    @Test func theTimeToWaitIsRead() {
        for (text, seconds) in [("try again in 7.66s", 7.66), ("Try again in 1m7.5s.", 67.5), ("try again in 340ms", 0.34), ("try again in 2h5m", 7_500), ("later", 30)] {
            #expect(abs(StyleCheck.Limit.pause(in: Data(text.utf8)) - seconds) < 0.001, "\(text)")
        }
    }

    @Test func itStopsByItself() async throws {
        let service = Service(status: 200, answer: "Can you ask Priya to look at the draft before Friday?")
        let few = try await run(service, requests: 3)
        #expect(few.stoppedEarly && few.requests == 3 && few.outcomes.count == 3 && !StyleCheck.summary(few).passed)
        let failing = try await run(Service(status: 500, answer: ""), requests: 3)
        #expect(failing.stoppedEarly && failing.requests == 3)
        let dear = try await run(service, cost: 0.03)
        #expect(dear.stoppedEarly && dear.outcomes.count < 4 && dear.costAtMostUSD <= 0.03 && !dear.outcomes.isEmpty)
    }

    // MARK: The way the app runs it, from the real file to the report

    /// Repeats what was said, and keeps every instruction it was given.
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
            let answer = said.trimmingCharacters(in: .whitespacesAndNewlines)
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

    /// As many as a run needs at least.
    private static var enough: [[String: Any]] { (0..<40).map { ["kind": "task", "say": "number \($0) \(long)", "keep": [String](), "avoid": [String]()] } }

    /// A file like the one a real run gets, with the dictations of December 24, 2026, which were used, and long ones.
    private func usedCases(in root: URL) throws -> URL {
        let folder = casesFile.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("shared/PersonalFlowContracts/Tests/StyleRewrites")
        var whole = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: casesFile)) as? [String: Any])
        // Its own kinds are from before there were fixed ones.
        let used = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("measured3-cases.json"))) as? [[String: Any]])
        whole["cases"] = used + Self.enough.prefix(20)
        let file = root.appendingPathComponent("used.json")
        try JSONSerialization.data(withJSONObject: whole).write(to: file)
        return file
    }

    private static func report(_ file: URL) throws -> StyleCheck.Report {
        try JSONDecoder().decode(StyleCheck.Report.self, from: Data(contentsOf: file))
    }

    @Test func everyRequestCarriesTheStylesOwnInstruction() async throws {
        // All seven are tried, also the ones that are held back.
        #expect(ToneProfile.released.isStrictSubset(of: ToneProfile.rewriting))
        try await withFolder { root in
            let casesFile = try usedCases(in: root)
            let file = root.appendingPathComponent("report.json"), service = Echo()
            let check = try JSONDecoder().decode(StyleCheck.self, from: Data(contentsOf: casesFile))
            let sent = check.cases.flatMap { check.styles + (StyleCheck.words($0.say).count >= StyleCheck.longWords ? ["auto"] : []) }
            var lines: [String] = []
            try? await StyleCheck.run(cases: casesFile, report: file, limit: .init(cost: 100, inner: service), config: { keys }, show: { lines.append($0) })
            let report = try Self.report(file)
            #expect(report.isFinished && !report.stoppedEarly && report.requests == sent.count && service.systems.count == sent.count)
            #expect(report.outcomes.count == 420 && report.outcomes.allSatisfy { $0.verdict != .providerError })
            #expect(check.styles.allSatisfy { style in lines.contains { $0.hasPrefix("\(style): ") } })
            for (index, system) in service.systems.enumerated() {
                let id = sent[index]
                guard id != "auto" else { continue }
                let own = try #require(ToneProfile.$released.withValue(ToneProfile.rewriting) { ToneProfile.original(id: id) })
                #expect(system.contains("Style/Tone (\(own.name)): \(own.instructions)") && system.contains("dictated speech to rewrite"), "\(id)")
                // The light tone of the same name, which ships until the style is released.
                if let light = ToneProfile.original(id: id), light.allowedFreedom == .light { #expect(!system.contains(light.instructions), "\(id)") }
            }
        }
    }

    @Test func theReportGrowsWithEveryResult() async throws {
        try await withFolder { root in
            let casesFile = try usedCases(in: root), file = root.appendingPathComponent("report.json")
            let sizes = OSAllocatedUnfairLock(initialState: [Int]())
            let service = Echo { _ in
                let report = try? Self.report(file)
                sizes.withLock { $0.append(report.map { $0.isFinished ? -1 : $0.outcomes.count } ?? -1) }
            }
            // The limit is reached, and what was measured is there.
            await #expect(throws: StyleCheck.Failure.notPassed) {
                try await StyleCheck.run(cases: casesFile, report: file, limit: .init(requests: 7, inner: service), config: { keys }, show: { _ in })
            }
            #expect(sizes.withLock { $0 } == [0, 1, 2, 3, 4, 5, 6])
            let report = try Self.report(file)
            #expect(report.stoppedEarly && report.isFinished && report.requests == 7 && report.outcomes.count == 7)
        }
    }

    @Test func aTrialMayBeSmallAndPassesNothing() async throws {
        try await withFolder { root in
            let file = root.appendingPathComponent("cases.json"), report = root.appendingPathComponent("report.json")
            let samples = Array(Self.enough.prefix(3))
            try JSONSerialization.data(withJSONObject: ["styles": ["precise"], "cases": samples, "trial": true]).write(to: file)
            var lines: [String] = []
            await #expect(throws: StyleCheck.Failure.notPassed) {
                try await StyleCheck.run(cases: file, report: report, limit: .init(inner: Echo()), config: { keys }, show: { lines.append($0) })
            }
            let saved = try Self.report(report)
            #expect(saved.isTrial == true && saved.outcomes.count == 3 && lines.last?.contains("trial") == true)
            #expect(StyleCheck.trialCost < 0.1 && StyleCheck.trialRequests <= 200)
        }
    }

    @Test func oneFailureEndsNothing() async throws {
        // A dictation without words cannot be written in any style.
        let check = StyleCheck(styles: ["work"], cases: [
            .init(kind: "names", say: "", keep: [], avoid: []),
            .init(kind: "names", say: "um can you ask Priya to look at the the draft before Friday", keep: ["Priya"], avoid: []),
        ])
        let report = try await check.run(config: { keys }, limit: .init(inner: Service(status: 200, answer: "Can you ask Priya to look at the draft before Friday?")))
        #expect(report.outcomes.map(\.verdict) == [.providerError, .accepted] && report.outcomes[0].reason == "failed" && report.isFinished)
    }

    @Test func itSaysWhereItStoppedBeforeAnythingIsSent() async throws {
        try await withFolder { root in
            let service = Echo()
            func stop(_ styles: [String], report: String = UUID().uuidString, keep: [String] = [], count: Int = 40, config: () throws -> CloudConfig) async throws -> StyleCheck.Failure? {
                let file = root.appendingPathComponent("cases.json")
                var samples = Array(Self.enough.prefix(count))
                samples[0]["keep"] = keep
                try JSONSerialization.data(withJSONObject: ["styles": styles, "cases": samples]).write(to: file)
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
            // Nobody said it, so every rewrite would count as wrong.
            #expect(try await stop(["precise"], keep: ["Priya"], config: noKeys) == .flawed(cases: [1]))
            #expect(try await stop(["precise"], count: 39, config: noKeys) == .tooFew("too few cases to give a result for precise"))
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
            #expect(throws: StyleCheck.Failure.heldBack(style: "personal")) {
                try StyleCheck(styles: ["personal"], cases: []).verifyStyles(in: light)
            }
        }
    }
}
