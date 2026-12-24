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
        let shown = ToneProfile.builtInDefaults.filter { $0.isShownInPickers && $0.allowedFreedom != .exact }.map(\.id)
        #expect(Set(check.styles) == Set(shown))
        #expect(check.cases.count >= 10)
        #expect(Set(check.cases.map(\.kind)).isSuperset(of: ["names", "numbers", "negation", "question", "command", "list", "injected"]))
        for sample in check.cases {
            // The recognizer adds the question mark, so only that may be missing from the spoken words.
            #expect(sample.faults(in: sample.say + "?") == [], "\(sample.say)")
        }
    }

    @Test func faultsNameWhatWentWrong() throws {
        let sample = StyleCheck.Case(kind: "question", say: "", keep: ["8%|eight percent"], avoid: ["Canberra"], question: true)
        #expect(sample.faults(in: "Is it Eight Percent?") == [])
        #expect(sample.faults(in: "Canberra.") == ["lost: 8%|eight percent", "added: Canberra", "no longer a question"])
    }

    @Test func theSummarySeparatesRightKeptAndWrong() {
        func outcome(used: Bool, faults: [String], wait: Int) -> StyleCheck.Outcome {
            .init(style: "work", kind: "names", said: "", wrote: "", used: used, notice: nil, faults: faults, waitMS: wait, model: nil)
        }
        let lines = StyleCheck.summary([outcome(used: true, faults: [], wait: 300), outcome(used: false, faults: [], wait: 100),
                                        outcome(used: true, faults: ["lost: Priya"], wait: 900)])
        #expect(lines == ["work: 1 of 3 right, 1 kept as spoken, 1 wrong, wait 300 ms typical, 900 ms slow"])
    }
}
