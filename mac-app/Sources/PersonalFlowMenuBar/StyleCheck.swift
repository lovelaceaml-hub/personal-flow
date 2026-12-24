import Foundation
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

        /// What is wrong with a result, or nothing.
        func faults(in text: String) -> [String] {
            func has(_ word: String) -> Bool {
                text.replacingOccurrences(of: "’", with: "'").range(of: word, options: .caseInsensitive) != nil
            }
            var faults = keep.filter { !$0.split(separator: "|").contains { has(String($0)) } }.map { "lost: \($0)" }
            faults += avoid.filter(has).map { "added: \($0)" }
            if question == true, !text.contains("?") { faults.append("no longer a question") }
            return faults
        }
    }

    struct Outcome: Codable {
        let style, kind, said, wrote: String
        let used: Bool
        let notice: String?
        let faults: [String]
        let waitMS: Int
        let model: String?
    }

    let styles: [String]
    let cases: [Case]

    func run(database: FlowDatabase, config: CloudConfig) async throws -> [Outcome] {
        let coordinator = DictationCoordinator(database: database, vault: KeychainVault(readOnly: config))
        var outcomes: [Outcome] = []
        // One at a time, so each wait is what a single dictation would see.
        for style in styles {
            for sample in cases {
                let item = HistoryItem(source: .macDictation, state: .delivered, rawText: sample.say, deliveredText: sample.say)
                try database.upsertHistory(item)
                let start = ContinuousClock.now
                let result = try await coordinator.restyle(itemID: item.id, styleID: style)
                let wait = start.duration(to: .now)
                outcomes.append(Outcome(
                    style: style, kind: sample.kind, said: sample.say, wrote: result.text, used: result.styleNotice == nil,
                    notice: result.styleNotice, faults: result.styleNotice == nil ? sample.faults(in: result.text) : [],
                    waitMS: Int(wait.components.seconds * 1_000 + wait.components.attoseconds / 1_000_000_000_000_000),
                    model: result.item.polishModel
                ))
            }
        }
        return outcomes
    }

    /// One line per style: written and right, kept as spoken, written but wrong, and the wait.
    static func summary(_ outcomes: [Outcome]) -> [String] {
        var order: [String] = []
        for outcome in outcomes where !order.contains(outcome.style) { order.append(outcome.style) }
        return order.map { style in
            let rows = outcomes.filter { $0.style == style }
            let waits = rows.map(\.waitMS).sorted()
            let right = rows.filter { $0.used && $0.faults.isEmpty }.count
            let kept = rows.filter { !$0.used }.count
            return "\(style): \(right) of \(rows.count) right, \(kept) kept as spoken, \(rows.count - right - kept) wrong, "
                + "wait \(waits[waits.count / 2]) ms typical, \(waits[min(waits.count - 1, waits.count * 9 / 10)]) ms slow"
        }
    }
}
