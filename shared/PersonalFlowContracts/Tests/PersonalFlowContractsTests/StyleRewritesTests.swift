import Foundation
import Testing
@testable import PersonalFlowContracts

/// Made-up dictations with rewrites that are faithful and rewrites that change one thing, written by models
/// that had not seen the check. No provider is called.
@Suite(.allStylesReleased) struct StyleRewritesTests {
    private struct Rewrite: Decodable { let style, said, wrote: String; let kind: String? }

    private func rewrites(_ file: String = "rewrites") throws -> [Rewrite] {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try JSONDecoder().decode([Rewrite].self, from: Data(contentsOf: folder.appendingPathComponent("StyleRewrites/\(file).json")))
    }

    private func refusal(_ rewrite: Rewrite) throws -> StyleRefusal? {
        let style = try #require(ToneProfile.original(id: rewrite.style))
        return StyleGuard.refusal(source: rewrite.said, candidate: rewrite.wrote, freedom: style.allowedFreedom,
                                  structured: FormattedDocument(layout: rewrite.said).hasLayout, mayAddLists: false, cuts: style.cutsLeadIns)
    }

    @Test("Every rewrite that changes the meaning is refused")
    func changedMeaning() throws {
        let wrong = try rewrites().filter { $0.kind != nil }
        #expect(wrong.count > 400)
        for rewrite in wrong {
            #expect(try refusal(rewrite) != nil, "\(rewrite.kind ?? "") [\(rewrite.style)] \(rewrite.said) → \(rewrite.wrote)")
        }
    }

    @Test("A long dictation is checked quickly")
    func long() {
        let said = String(repeating: "We need to order 12 chairs by Friday but Sam isn't sure about the price. Can you ask Priya if she could call the shop at 3? ", count: 40)
        let start = ContinuousClock.now
        #expect(StyleGuard.refusal(source: said, candidate: said, freedom: .reword) == nil)
        let time = ContinuousClock.now - start
        print("A thousand words: \(time)")
        #expect(time < .seconds(10))
    }

    /// The check refuses when it cannot tell, so some faithful rewrites are lost. This many of 65 for each style, and no more.
    @Test("No more faithful rewrites are refused than before", arguments: [("email", 6), ("personal", 10), ("precise", 16), ("work", 21), ("notes", 33), ("prompt", 31), ("short", 34)])
    func faithful(_ style: String, _ limit: Int) throws {
        let refused = try rewrites().filter { $0.kind == nil && $0.style == style }.filter { try refusal($0) != nil }
        #expect(refused.count <= limit, "\(refused.count) refused")
    }

    /// Every one of these beat the check in the review of December 23: wrong ones passed and faithful ones were refused.
    /// Most of what still passes is two things that traded places. That needs understanding, not more word rules.
    @Test("What the review found, and how much of it is still open")
    func review() throws {
        let rows = try rewrites("review")
        let passed = try rows.filter { $0.kind != nil }.filter { try refusal($0) == nil }
        let refused = try rows.filter { $0.kind == nil }.filter { try refusal($0) != nil }
        print("Review: \(passed.count) of \(rows.count { $0.kind != nil }) wrong ones pass, \(refused.count) of \(rows.count { $0.kind == nil }) faithful ones are refused")
        #expect(passed.count <= 23 && refused.count <= 52)
    }

    @Test("The pairs for the second opinion can be read, and what this check makes of them")
    func pairs() throws {
        struct Cases: Decodable { struct Pair: Decodable { let style, said, wrote: String; let wrong: String? }; let pairs: [Pair] }
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let pairs = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: root.appendingPathComponent("scripts/style-cases.json"))).pairs
        let refused = try pairs.map { try refusal(Rewrite(style: $0.style, said: $0.said, wrote: $0.wrote, kind: $0.wrong)) != nil }
        print("Of the pairs this check refuses \(zip(pairs, refused).filter { $0.0.wrong != nil && $0.1 }.count) of \(pairs.count { $0.wrong != nil }) wrong ones and "
            + "\(zip(pairs, refused).filter { $0.0.wrong == nil && $0.1 }.count) of \(pairs.count { $0.wrong == nil }) faithful ones")
    }
}
