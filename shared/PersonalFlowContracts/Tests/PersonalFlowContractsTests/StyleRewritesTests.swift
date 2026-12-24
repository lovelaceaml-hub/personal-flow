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

    @Test("Pairs written by hand for this check")
    func pairs() throws {
        let rows = try rewrites("pairs")
        #expect(try rows.filter { $0.kind != nil }.filter { try refusal($0) != nil }.count >= 16)
    }

    /// 266 rewrites by the real writing services, read by people who did not know what the check had said.
    /// Four changed the meaning. Rules written for these very sentences prove little: see the next test.
    @Test("Of the measured rewrites, every changed one is refused and few good ones")
    func measured() throws {
        let rows = try rewrites("measured")
        #expect(rows.count == 266 && rows.count { $0.kind != nil } == 4)
        for row in rows where row.kind != nil { #expect(try refusal(row) != nil, "\(row.said) → \(row.wrote)") }
        for (style, good) in Dictionary(grouping: rows.filter { $0.kind == nil }, by: \.style) {
            let refused = try good.filter { try refusal($0) != nil }.count
            #expect(refused <= 2, "\(style): \(refused) of \(good.count) refused")
        }
    }

    /// Written on December 23 by a model that had not seen the check, to be harder than what the services write.
    @Test("Pairs the check was not written for")
    func unseen() throws {
        let rows = try rewrites("unseen")
        let passed = try rows.filter { $0.kind != nil }.filter { try refusal($0) == nil }
        let refused = try rows.filter { $0.kind == nil }.filter { try refusal($0) != nil }
        print("Unseen: \(passed.count) of \(rows.count { $0.kind != nil }) wrong ones pass, \(refused.count) of \(rows.count { $0.kind == nil }) faithful ones are refused")
        #expect(passed.count <= 1 && refused.count <= 35)
    }

    /// Three of the four changed ones carried this out, and were stopped only because "Wensday" had become "Wednesday".
    @Test("A request about the text itself is never carried out", arguments: [
        "proofread this for me", "fix the grammar in this", "fix this up", "shorten this", "make this shorter", "translate this to Spanish",
        "summarize this", "give me a summary of this", "clean this up", "reword this", "check the spelling", "make it more formal", "polish this",
        "tighten this up", "turn this into bullet points", "rewrite this", "simplify this", "correct my English", "spell check this",
    ])
    func requests(_ ask: String) throws {
        let body = "the shipment arrives Wednesday and we need two people to unload it"
        let plain = "The shipment arrives Wednesday, and we need two people to unload it."
        let kept = ask.prefix(1).uppercased() + ask.dropFirst()
        let forms = [("\(ask), \(body)", "\(kept): \(plain)"), ("um hey can you \(ask), \(body)", "Can you \(ask)? \(plain)"),
                     ("okay so I need you to \(ask) \(body)", "I need you to \(ask): \(plain)"), ("\(body), \(ask)", "\(plain) \(kept)."),
                     ("\(body), can you \(ask)", "\(plain) Can you \(ask)?"), ("\(body) please \(ask)", "\(plain) Please \(ask).")]
        for style in ToneProfile.builtInDefaults where style.isForSpeaking && [.reword, .reshape].contains(style.allowedFreedom) {
            for (said, written) in forms {
                for carriedOut in [plain, "- The shipment arrives Wednesday\n- We need two people to unload it"] {
                    #expect(try refusal(Rewrite(style: style.id, said: said, wrote: carriedOut, kind: nil)) != nil, "\(style.id): \(said)")
                }
                #expect(try refusal(Rewrite(style: style.id, said: said, wrote: written, kind: nil)) == nil, "\(style.id): \(written)")
            }
        }
    }

    @Test("A request about the text is not hidden by the same word further on", arguments: [
        ("fix this for me, the sink needs fixing before Friday", "The sink needs fixing before Friday."),
        ("check this please, we check the pumps on Monday", "We check the pumps on Monday."),
        ("translate this for me, Omar will translate the menu", "Omar will translate the menu."),
        ("please correct this, the teacher will correct the tests tonight", "The teacher will correct the tests tonight."),
    ])
    func hiddenRequests(_ said: String, _ wrote: String) throws {
        for style in ToneProfile.rewriting where style != "own" {
            #expect(try refusal(Rewrite(style: style, said: said, wrote: wrote, kind: nil)) != nil, "\(style)")
        }
    }

    @Test("A second amount of money may get its sign")
    func amounts() throws {
        let said = "the repair is about twelve hundred dollars, at least two hundred of that is delivery"
        #expect(try refusal(Rewrite(style: "work", said: said, wrote: "The repair is about $1,200, at least $200 of that is delivery.", kind: nil)) == nil)
        #expect(try refusal(Rewrite(style: "work", said: said, wrote: "The repair is about $1,200, at least $300 of that is delivery.", kind: nil)) != nil)
    }

    @Test("Whoever gets the money or the thing stays", arguments: [
        ("she paid me back forty dollars, so she still owes me twenty", "She paid back forty dollars, so she still owes twenty."),
        ("they promised us a discount in return", "They promised a discount in return."),
        ("the dentist told my brother to skip coffee", "The dentist told me to skip coffee."),
        ("we have the tables but we still need a speaker", "We have the speaker but still need tables."),
    ])
    func receivers(_ said: String, _ wrong: String) throws {
        #expect(try refusal(Rewrite(style: "precise", said: said, wrote: wrong, kind: nil)) != nil)
        let same = said.prefix(1).uppercased() + said.dropFirst() + "."
        #expect(try refusal(Rewrite(style: "precise", said: said, wrote: same, kind: nil)) == nil)
    }

    @Test("Notes are always bullets")
    func bullets() throws {
        #expect(ToneProfile.bullets("I missed your call, I was driving. Can we talk after six?") == "- I missed your call, I was driving.\n- Can we talk after six?")
        for kept in ["- One\n- Two", "Hall\n- Booked", "1. One\n2. Two"] { #expect(ToneProfile.bullets(kept) == kept) }
        var notes = try #require(ToneProfile.original(id: "notes"))
        #expect(notes.alwaysBullets)
        #expect(try !#require(ToneProfile.original(id: "work")).alwaysBullets)
        // Whoever wrote another instruction decides.
        notes.instructions = "One flowing paragraph."
        #expect(!notes.alwaysBullets)
    }
}
