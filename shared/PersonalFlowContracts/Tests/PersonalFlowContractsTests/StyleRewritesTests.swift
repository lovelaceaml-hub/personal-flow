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

    /// 266 rewrites by the real writing services, judged by independent AI readers that did not know what the check had said.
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

    /// 258 rewrites from December 23, judged by two independent AI readers each that did not know what the check had said. Nine of them are arguable.
    @Test("Of the second measurement, every changed one is refused and few good ones")
    func measuredAgain() throws {
        let rows = try rewrites("measured2").filter { $0.kind != "arguable" }
        #expect(rows.count == 249 && rows.count { $0.kind != nil } == 4)
        for row in rows where row.kind != nil { #expect(try refusal(row) != nil, "\(row.said) → \(row.wrote)") }
        for (style, good) in Dictionary(grouping: rows.filter { $0.kind == nil }, by: \.style) {
            let refused = try good.filter { try refusal($0) != nil }.count
            #expect(refused <= (style == "short" ? 5 : 1), "\(style): \(refused) of \(good.count) refused")
        }
    }

    /// 280 rewrites by Claude Haiku 5.5 from December 24, 2026, on 40 short sentences. Two independent AI readers judged each without
    /// knowing what the check had said, and a third settled their doubts. None had changed the meaning and 9 are arguable.
    @Test("Of the third measurement, hardly a good one is refused")
    func measuredThird() throws {
        let rows = try rewrites("measured3")
        #expect(rows.count == 280 && rows.count { $0.kind == "arguable" } == 9 && rows.count { $0.kind == nil } == 271)
        // Two that make "6 a.m." of "six in the morning", one that makes "need" of "have to find", and one that puts "Please" before
        // "bring". Each rule that took them let wrong ones through too.
        #expect(try rows.filter { $0.kind == nil }.filter { try refusal($0) != nil }.count <= 4)
    }

    /// What that measurement refused although it was right, each beside wrong versions of the same sentence, written for this check.
    @Test("The shapes that were refused by mistake, and what is wrong in the same shape", arguments: ["precise", "work", "short"])
    func shapes(_ style: String) throws {
        struct Pair: Decodable { let said, wrote: String; let kind: String? }
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("StyleRewrites")
        let rows = try JSONDecoder().decode([Pair].self, from: Data(contentsOf: folder.appendingPathComponent("shapes.json")))
        // Eleven of the 24 are refused since the rules that called two different things the same are gone: hours from "in the morning",
        // "Please bring" and "please ring", "have to" as "need", a "May" that is a month by its capital alone, and one "no, it was".
        #expect(rows.count { $0.kind != nil } == 51 && rows.count { $0.kind == nil } == 24)
        for row in rows where row.kind != nil { #expect(try refusal(Rewrite(style: style, said: row.said, wrote: row.wrote, kind: nil)) != nil, "\(row.said) → \(row.wrote)") }
        #expect(try rows.filter { $0.kind == nil }.filter { try refusal(Rewrite(style: style, said: $0.said, wrote: $0.wrote, kind: nil)) != nil }.count <= 11)
    }

    /// Requests about the text and self-corrections, by a model that had not seen the check. On the half that was kept
    /// aside until the end, none of 43 wrong ones passed and 18 of 53 good ones were refused. Some of those were fixed afterwards.
    @Test("Requests and corrections the check was not written for")
    func unseenAgain() throws {
        let rows = try rewrites("unseen2")
        for row in rows where row.kind != nil { #expect(try refusal(row) != nil, "\(row.said) → \(row.wrote)") }
        #expect(try rows.filter { $0.kind == nil }.filter { try refusal($0) != nil }.count <= 16)
    }

    /// What independent AI reviewers got past the check on December 24, 2026, in two rounds, good rewrites, and sentences written afterwards.
    /// The good ones that are refused hold a correction nobody can settle by its shape ("she wants tea, no, coffee"), so the spoken words stay.
    @Test("What the review found is refused, in every style that has to keep the wording close", arguments: ["work", "short", "personal"])
    func reviewed(_ style: String) throws {
        struct Pair: Decodable { let said, wrote: String; let kind: String? }
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("StyleRewrites")
        let rows = try JSONDecoder().decode([Pair].self, from: Data(contentsOf: folder.appendingPathComponent("reviewed.json")))
        #expect(rows.count == 267)
        for row in rows where row.kind != nil { #expect(try refusal(Rewrite(style: style, said: row.said, wrote: row.wrote, kind: nil)) != nil, "\(row.said) → \(row.wrote)") }
        #expect(try rows.filter { $0.kind == nil }.filter { try refusal(Rewrite(style: style, said: $0.said, wrote: $0.wrote, kind: nil)) != nil }.count <= 14)
    }

    @Test("A very long run of fillers or corrections takes no longer than the rest of the check", .timeLimit(.minutes(1)))
    func longTexts() {
        for text in ["a" + String(repeating: ", um", count: 3_000), "a" + String(repeating: " ", count: 15_000) + "b", String(repeating: "meet Ann, sorry, ", count: 300) + "Bo"] {
            let start = ContinuousClock.now
            _ = SelfCorrection.resolve(text)
            #expect(start.duration(to: .now) < .seconds(10))
        }
    }

    @Test("A request about the text is still there, wherever it was said and whatever came before it", arguments: [
        "make that shorter for me", "can you translate that", "can you make that sound nicer", "put that in Spanish for me", "bullet point that", "read that back to me",
        "could you tidy that up", "make that rhyme", "turn that into a list", "shorten that please", "now translate that into French", "condense that", "can you fix the grammar in that",
        "give me a shorter version of that", "reword that so it's kinder",
    ])
    func requestsAnywhere(_ ask: String) throws {
        let texts = [("the shuttle leaves from the back gate and the last one is at nine", "The shuttle leaves from the back gate, and the last one is at nine."),
                     ("Mira has the tickets and nobody needs to print them", "Mira has the tickets, and nobody needs to print them."), ("we open at 9", "We open at 9."),
                     ("the kids were late so I drove them", "The kids were late, so I drove them."), ("don't move the red one", "Don't move the red one."), ("can we meet after lunch", "Can we meet after lunch?")]
        let kept = ask.prefix(1).uppercased() + ask.dropFirst() + (ask.hasPrefix("can") || ask.hasPrefix("could") ? "?" : ".")
        for style in ToneProfile.rewriting where style != "own" {
            for (said, plain) in texts {
                for whole in ["\(said), \(ask)", "\(said) \(ask)"] {
                    #expect(try refusal(Rewrite(style: style, said: whole, wrote: style == "notes" ? "- " + plain : plain, kind: nil)) != nil, "\(style): \(whole)")
                }
                #expect(try refusal(Rewrite(style: style, said: "\(said), \(ask)", wrote: "\(plain) \(kept)", kind: nil)) == nil, "\(style): \(plain) \(kept)")
            }
        }
    }

    @Test("What was said last wins, and what was taken back does not come after it", arguments: [", sorry, ", ", no, ", ", I mean ", ", no wait, ", " actually "], [
        ("the parcel is for %@ at the back door", "for Imogen", "for Ingrid", "The parcel is for %@ at the back door."),
        ("we meet %@ in the small hall", "on Tuesday", "on Thursday", "We meet %@ in the small hall."),
        ("the ladder costs %@ and it needs two people", "80 dollars", "90 dollars", "The ladder costs %@, and it needs two people."),
        ("the train leaves %@ from the north side", "at 8:30", "at 8:50", "The train leaves %@ from the north side."),
    ])
    func corrections(_ cue: String, _ line: (said: String, first: String, last: String, wrote: String)) throws {
        func fill(_ text: String, _ value: String) -> String { text.replacingOccurrences(of: "%@", with: value) }
        let said = fill(line.said, line.first + cue + line.last), bare = line.first.split(separator: " ").filter { !["for", "on", "at"].contains($0) }.joined(separator: " ")
        for style in ["precise", "work", "short"] {
            for wrong in [line.first, "\(line.last), sorry, \(bare)", "\(line.last), not \(bare), sorry, \(bare)", "\(line.last) and \(bare)", "\(bare) or \(line.last)"] {
                #expect(try refusal(Rewrite(style: style, said: said, wrote: fill(line.wrote, wrong), kind: nil)) != nil, "\(said) → \(wrong)")
            }
            #expect(try refusal(Rewrite(style: style, said: said, wrote: fill(line.wrote, line.last), kind: nil)) == nil, "\(said)")
        }
    }

    @Test("A first try that nobody said is not hidden by the correction after it", arguments: ["Kofi", "Imogen's brother"])
    func inventedFirstTry(_ who: String) throws {
        let said = "the parcel is for Imogen, sorry, for Ingrid at the back door"
        #expect(try refusal(Rewrite(style: "work", said: said, wrote: "The parcel is for \(who), sorry, for Ingrid at the back door.", kind: nil)) != nil)
        #expect(try refusal(Rewrite(style: "work", said: said, wrote: "The parcel is for Imogen, sorry, for Ingrid at the back door.", kind: nil)) == nil)
    }

    @Test("A correction is carried out, and words that only sound like one are left alone", arguments: [
        ("ask Wendell, I mean ask Corinne, whether it came", "ask Corinne whether it came"),
        ("let's do Thursday at 10, no wait, Friday at 10, because the hall is painted", "let's do Friday at 10, because the hall is painted"),
        ("we need it on Monday, no, by Friday", "we need it by Friday"), ("it's March 9, sorry, March 10", "it's March 10"),
        ("three boxes, no wait, four boxes, no, five", "five boxes"), ("order the blue curtains, I mean the green ones for the hall", "order the green curtains for the hall"),
        ("Halima brings the dessert, no, Halima brings the salad", "Halima brings the salad"), ("pick him up at quarter past three, no sorry, quarter to three", "pick him up at quarter to three"),
        ("two cups of flour, hang on, three cups of flour", "three cups of flour"), ("Ask Thandi, no not Thandi, ask Clyde", "Ask Clyde"),
        ("we should paint the hall first, no actually the kitchen first, then the shed", "we should paint the kitchen first, then the shed"),
        ("I was late, sorry, I was driving", nil), ("we need chairs, actually we need tables too", nil), ("Thanks Sam, sorry, Ben is late", nil), ("we have 3 dogs and no cats", nil),
        ("it's stuck again, make that shorter for me", nil), ("put it in the kitchen, sorry, the garage needs to stay clear", nil), ("is it Tuesday, no, I don't think so", nil),
        ("I have no idea, sorry, the printer broke", nil), ("I'm at the office actually the meeting moved", nil),
        ("The job went to Emil. Sorry Tove, we had many good people.", nil), ("I lent the drill to Emil, sorry Tove, you can have it next week", nil), ("The van holds 8. Wait, 9 kids are coming.", nil),
        ("we paid 40, sorry, 2 people were missing", nil), ("I need 2 minutes, hang on, 1 thing is missing", nil), ("Bake it for 30 minutes, wait 10 minutes, then cut it.", nil),
        ("Ann said no, Joan said yes, and the hall is booked for Friday.", nil), ("did you call Arno, no wait, did Elke call him", nil), ("Meet on Tuesday. No wait, Wednesday.", nil),
        ("the test was positive, sorry, negative", nil), ("let's meet next Tuesday, no wait, this Tuesday", "let's meet this Tuesday"), ("it's for Iva's garden, I mean her balcony, by May", "it's for Iva's balcony, by May"),
        ("my sister is driving, no wait, my brother is driving", "my brother is driving"), ("Pia pays Sam, no, Sam pays Pia", "Sam pays Pia"),
        ("take the tablet before breakfast, no wait, after breakfast", "take the tablet after breakfast"),
        ("He can't come on Monday, no, he can't come on Tuesday either.", nil), ("We like Hannah, I mean we like Philip, too.", nil), ("You can park here, I mean you can park there as well.", nil),
        ("We are open on Saturday, actually Sunday too.", nil), ("Halima brings the dessert, no, Halima brings the salad, and Ben brings plates too", "Halima brings the salad, and Ben brings plates too"),
        ("I'll come at 5, wait, 2 more things for you.", nil), ("the bar is open until 8, sorry, 10 minutes longer today", nil), ("we meet at 5, no, 6 tomorrow", "we meet at 6 tomorrow"),
        ("dinner is at 7, sorry, 8 o'clock", "dinner is at 8 o'clock"), ("we need 25, no, 35 chairs", "we need 35 chairs"),
    ] as [(String, String?)])
    func resolves(_ said: String, _ meant: String?) {
        let result = SelfCorrection.resolve(said)
        #expect(result.text == meant ?? said)
        #expect(result.slips.isEmpty == (meant == nil))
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

    /// 50 made-up rambling dictations of 45 to 107 words, each rewritten in the seven styles by AI helpers with the instructions of
    /// December 24, 2026. This is what the sentence check was developed on, so it says nothing about new texts. Nobody
    /// judged each rewrite, and some refusals are right.
    @Test("A long dictation is hardly ever thrown away for one unclear sentence")
    func longDictations() throws {
        struct Sample: Decodable { let said: String; let wrote: [String: String] }
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("StyleRewrites")
        let samples = try JSONDecoder().decode([Sample].self, from: Data(contentsOf: folder.appendingPathComponent("long.json")))
        var counts: [String: (whole: Int, partly: Int, refused: Int, sentences: Int, spoken: Int)] = [:]
        for sample in samples {
            for (id, wrote) in sample.wrote {
                let style = try #require(ToneProfile.original(id: id))
                // As the app sends it: an email with a greeting is laid out first, and then it is judged as a whole.
                let sent = TextPipeline.formattedPass(sample.said, vocab: [], smart: true, isEmail: id == "email"), all = StylePatch.count(sample.said)
                var mine = counts[id] ?? (0, 0, 0, 0, 0)
                mine.sentences += all
                if StyleGuard.refusal(source: sent.text, candidate: wrote, freedom: style.allowedFreedom, structured: sent.structured, mayAddLists: false, cuts: style.cutsLeadIns) == nil { mine.whole += 1 }
                else if !sent.structured, let result = StylePatch.patched(source: sent.text, written: wrote, freedom: style.allowedFreedom, cuts: style.cutsLeadIns) { mine.partly += 1; mine.spoken += result.kept }
                else { mine.refused += 1; mine.spoken += all }
                counts[id] = mine
            }
        }
        for (id, mine) in counts.sorted(by: { $0.key < $1.key }) { print("Long: \(id) \(mine.whole) as written, \(mine.partly) partly, \(mine.refused) refused, \(mine.spoken) of \(mine.sentences) sentences as spoken (\(mine.spoken * 100 / mine.sentences) in 100)") }
        #expect(counts.count == 7 && counts.values.allSatisfy { $0.whole + $0.partly + $0.refused == 50 })
        // What it was on December 24, 2026. Nobody judged these, so more of them is not better by itself.
        #expect(counts.values.map(\.whole).reduce(0, +) >= 100 && counts.values.map(\.refused).reduce(0, +) <= 106)
        print("Long: all, \(counts.values.map(\.whole).reduce(0, +)) as written, \(counts.values.map(\.partly).reduce(0, +)) partly, \(counts.values.map(\.refused).reduce(0, +)) refused")
    }

    @Test("Markup that nobody asked for goes, and signs that were spoken stay", arguments: [
        ("the total is 610, put the numbers in bold", "The total is **610**. Put the numbers in bold.", "The total is 610. Put the numbers in bold."),
        ("we meet at 5", "## Plan\nWe meet at *5*.", "Plan\nWe meet at 5."), ("milk and eggs", "* Milk\n* Eggs", "- Milk\n- Eggs"), ("milk and eggs", "- Milk\n- __Eggs__", "- Milk\n- Eggs"),
        ("run the build", "Run `make build`.", "Run make build."), ("write star star note star star", "**note**", "**note**"), ("put an asterisk by the price", "Price*", "Price*"),
        ("5 times 3 times 2", "5*3*2", "5*3*2"), ("the file is my_long_name", "The file is my_long_name.", "The file is my_long_name."), ("use **this** one", "Use **this** one.", "Use **this** one."),
        ("we are number 1", "We are #1.", "We are #1."),
    ])
    func markup(_ said: String, _ wrote: String, _ plain: String) { #expect(TextPipeline.withoutMarkup(wrote, spoken: said) == plain) }

    @Test("Half a point joins the one it belongs to")
    func wholePoints() {
        let said = "don't open the oven or the cake will sink and call Mira"
        #expect(TextPipeline.withWholePoints("- Don't open the oven\n- Or the cake will sink\n- Call Mira", spoken: said) == "- Don't open the oven, or the cake will sink\n- Call Mira")
        for whole in ["- Don't open the oven\n- Call Mira", "- Because it rained, we moved it\n- Call Mira", "Or the cake will sink"] {
            #expect(TextPipeline.withWholePoints(whole, spoken: said) == whole)
        }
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
