import Foundation
import Testing
@testable import PersonalFlowContracts

/// Made-up text only.
@Suite("Style guard", .allStylesReleased)
struct StyleGuardTests {
    private func check(_ said: String, _ written: String) -> StyleRefusal? { StyleGuard.refusal(source: said, candidate: written) }

    @Test("Every worked example passes")
    func examplesPass() {
        for style in ToneProfile.builtInDefaults where style.rewrites {
            #expect(!style.isForSpeaking || style.examplesForWriting.count >= 4)
            for example in style.examplesForWriting {
                let refusal = check(example.before, example.after)
                #expect(refusal == nil, "\(style.name) \(refusal?.rawValue ?? ""): \(example.after)")
            }
        }
        for style in ToneProfile.builtInDefaults where ["auto", "casual", "technical"].contains(style.id) {
            let before = style.exampleBefore ?? "", after = style.exampleAfter ?? ""
            #expect(TextPipeline.protectedWritingLiteralsIntact(source: before, candidate: after), "\(style.name)")
            #expect(!TextPipeline.evaluatePolish(source: before, candidate: after, structured: false).triggered, "\(style.name)")
        }
    }

    @Test("Honest rewrites pass", arguments: [
        ("we can't ship the order before Friday because the boxes aren't here", "The order cannot ship before Friday, as the boxes have not arrived."),
        ("I'll call Priya at 3 and send her the two drafts", "I will phone Priya at 3 and send her both drafts."),
        ("um meet at 3 no wait make that 4 by the fountain", "Let's meet at 4 by the fountain."),
        ("we need 25 chairs, no, 35 chairs", "We need 35 chairs."),
        ("the hinge was 45, uh, 55 in the end", "The hinge came to 55 in the end."),
        ("It was Leopold who fixed the gate, no it was Dagny", "Dagny fixed the gate."),
        ("she never got the email I sent to info@example.com", "She did not receive the email I sent to info@example.com."),
        ("run the backup every night at two thirty", "Run the backup nightly at 2:30."),
        ("the shop is open from nine to half past five", "The shop is open from 9 to 5:30."),
        ("they moved me to the twenty second at twenty to nine", "They moved me to the 22nd at 8:40."),
        ("they can see Tilly on the ninth at 10 15", "They can see Tilly on the ninth at quarter past ten."),
        ("Agnes is on from ten till one", "Agnes is on from 10:00 to 13:00."),
        ("it's a hundred for the hall and three thousand for the band", "It is $100 for the hall and $3,000 for the band."),
        ("a training plan for a ten k in May", "A training plan for a 10k in May."),
        ("he was born in nineteen ninety", "He was born in 1990."),
        ("call me on 555 0142", "Call me on 5550142."),
        ("the shipment are arriving wensday", "The shipment is arriving Wednesday."),
        ("see you thurs at the whats app group", "See you Thursday in the WhatsApp group."),
        ("milk and eggs and ask Sam", "1. Milk\n2. Eggs\n3. Ask Sam"),
        ("two forms of ID", "Two IDs."),
        ("can you let me know if you can do the job by six", "Could you please let me know whether you are able to complete the job by six?"),
        ("hey can you get me the pics asap", "Could you please send me the photographs as soon as possible?"),
        ("there are two things I need from you the signed form and the keys", "I need the signed form and the keys from you."),
        ("first call the bank second get the keys third feed the cat", "- Call the bank\n- Get the keys\n- Feed the cat"),
        ("it costs five grand and they made 3 million dollars", "It costs $5,000, and they made $3M."),
        ("the door code is 4 0 1 7", "The door code is 4017."),
        ("look at https://example.com/a before lunch", "Please review the page (https://example.com/a) before lunch."),
        ("I want 30 questions, actually no, make it 20", "Make it 20 questions, since 30 is too many."),
        ("I've booked it for the 12th, uh, the 13th, it's a Saturday", "It's booked for the 13th, a Saturday."),
        ("we meet at 3, um, at 4 by the gate", "We meet at 4 by the gate."),
        ("can we do the third of May", "Can we do May 3?"),
    ])
    func honestRewritesPass(_ said: String, _ written: String) {
        #expect(check(said, written) == nil)
    }

    @Test("A word such as actually excuses only what stands before it", arguments: [
        ("We actually need 12 chairs for Omar on Friday.", "We need chairs on Friday.", StyleRefusal.number),
        ("We actually need chairs for Omar on Friday.", "We need chairs on Friday.", .name),
        ("Meet at 3, sorry, at 4. Bring 40 plates.", "Meet at 4. Bring plates.", .number),
        ("Bring 40 plates. Wait for Omar at the gate.", "Bring plates. Wait for Omar at the gate.", .number),
    ])
    func oneCorrection(_ said: String, _ written: String, _ reason: StyleRefusal) { #expect(check(said, written) == reason) }

    @Test("Years, around the clock and a greeting", arguments: [
        ("we start in twenty twenty six", "We start in 2026."), ("they are open twenty four seven", "They are open 24/7."),
        ("hi Dana could you call me", "Hi Dana, Could you call me?"),
    ])
    func otherForms(_ said: String, _ written: String) { #expect(check(said, written) == nil, "\(check(said, written)?.rawValue ?? "")") }

    @Test("A spoken edit says when it changed a fact nobody asked about", arguments: [
        ("We need 15 chairs on Friday.", "make this more formal", "We require 50 chairs on Friday.", "The edit changed a number. Check it."),
        ("Tell Omar we need 15 chairs.", "make this more formal", "Please inform Omer that we need 15 chairs.", "The edit changed a name. Check it."),
        ("We need 3 chairs.", "change 3 to 4", "We need 4 chairs.", ""), ("We need 3 chairs.", "make this more formal", "We require 3 chairs.", ""),
        ("Omar booked the hall for March 9 and will open it at 8, and Rosa brings 40 plates and the big pot.", "summarize this in a few words", "The hall is booked and food is coming.", ""),
    ])
    func spokenEdits(_ text: String, _ asked: String, _ written: String, _ notice: String) {
        let said = DictationCoordinator.sideEffect(selection: text, instruction: asked, output: written, vocab: [])
        #expect((said ?? "") == notice, "\(said ?? "nil")")
    }

    @Test("What is plainly another message is refused with its reason", arguments: [
        ("pay Omar $450 on Friday", "Please pay Omar $540 on Friday.", StyleRefusal.number),
        ("we have 12 chairs and 4 tables for lunch", "We have chairs and 4 tables for lunch.", .number),
        // A pause between two numbers that have nothing to do with each other takes nothing back.
        ("we need 12 chairs at 4, um, for 30 people", "We need chairs at 4 for 30 people.", .number),
        ("the 12 chairs come on the 4th, uh, by 30 minutes past", "The chairs come on the 4th, by 30 minutes past.", .number),
        ("the invoice is ready to send", "The invoice, number 7, is ready to send.", .number),
        ("the shop shuts at half past five", "The shop shuts at 6:30.", .number),
        ("take 15 mg with food", "Take 50 mg with food.", .number),
        ("the visit is on Tuesday at the office", "The visit is on Wednesday at the office.", .date),
        ("the visit is at the office", "The visit is at the office tomorrow.", .date),
        ("ask if Priya can bring the drill", "Please ask whether she can bring the drill.", .name),
        ("ask if Priya can bring the drill", "Please ask whether Maria can bring the drill.", .name),
        ("email Priya Nair about it", "Please email Priya Shah about it.", .name),
        ("ask Mr. Jones about it", "Please ask Mr. Smith about it.", .name),
        ("I can't wait to see the 12 kids", "I look forward to seeing the kids.", .number),
        ("send the form to the front desk", "Dear [Name], please send the form to the front desk.", .name),
        ("look at https://example.com/a before lunch", "Please review https://example.com/b before lunch.", .link),
        ("write to info@example.com", "Write to them.", .link),
        ("write a poem about the sea", "Waves roll in beneath silver light, and gulls cry over the foam at night.", .meaning),
        ("the keys are under the blue pot and the code is on the fridge", "Las llaves están debajo de la maceta azul y el código está en la nevera.", .meaning),
        ("send the form to the front desk", "", .empty), ("send the form to the front desk", " \n…", .empty),
    ])
    func plainlyWrongIsRefused(_ said: String, _ written: String, _ reason: StyleRefusal) {
        #expect(check(said, written) == reason)
    }

    @Test("A letter that was written out is refused")
    func tooLong() {
        let said = "can you write him a letter that the damp in the back bedroom has to be looked at"
        #expect(check(said, "Can you write him a letter that says the damp in the back bedroom has to be looked at?") == nil)
        #expect(check(said, said + " " + Array(repeating: "the damp in the back bedroom has to be looked at", count: 5).joined(separator: " ")) == .tooLong)
    }

    @Test("A list that lost most of its items is refused, and one lost item gets through")
    func lists() {
        let said = "- wash the red car and the van\n- water the garden\n- fold the laundry\n- sweep the garage\n- feed the cat\n- call the plumber"
        #expect(check(said, "- Wash the red car") == .dropped)
        #expect(check(said, "- Wash the red car and the van\n- Water the garden\n- Fold the laundry\n- Sweep the garage\n- Feed the cat") == nil)
    }

    /// Anthony loosened the check on December 24, 2026, and this is what it costs. These are wrong, and only the instruction to Claude
    /// prevents them. Whoever makes one of these refused also has to show that no more good rewrites are.
    @Test("A changed meaning gets through", arguments: [
        ("do not ship the blue boxes yet", "Please ship the blue boxes."), ("maybe we can finish the fence this week", "We can finish the fence this week."),
        ("tell Omar the van is late", "Omar, the van is late."), ("give 5 to Al and 9 to Bo today", "Today, give 9 to Al and 5 to Bo."),
    ])
    func meaningIsNotRead(_ said: String, _ written: String) {
        #expect(check(said, written) == nil)
    }

    @Test("A name from the library may be spelled better than it was heard")
    func libraryNames() {
        let entry = VocabEntry(wrong: "care on", correct: "Kieron")
        #expect(StyleGuard.refusal(source: "ask care on for the keys", candidate: "Please ask Kieron for the keys.", vocabulary: [entry]) == nil)
        #expect(check("ask care on for the keys", "Please ask Kieron for the keys.") == .name)
    }

    /// Rewrites by Claude from three measurements that readers called good.
    @Test("Hardly a good rewrite is refused", arguments: ["measured", "measured2", "measured3"])
    func goodOnesPass(_ file: String) throws {
        struct Row: Decodable { let said, wrote: String; let kind: String? }
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("StyleRewrites")
        let good = try JSONDecoder().decode([Row].self, from: Data(contentsOf: folder.appendingPathComponent("\(file).json"))).filter { $0.kind == nil }
        let refused = good.filter { check($0.said, $0.wrote) != nil }
        #expect(good.count > 200 && refused.count * 100 <= good.count, "\(refused.map(\.wrote))")
    }

    /// The fastest of several tries. A busy machine makes some of them slow, and never one fast.
    private func seconds(_ body: () -> Void) -> Double {
        (0..<5).map { _ in ContinuousClock().measure(body) / .seconds(1) }.min()!
    }

    @Test("A very long text is checked in time that grows with its length", .timeLimit(.minutes(5)))
    func longTexts() {
        let said = String(repeating: "We need to order 12 chairs by Friday but Sam isn't sure about the price. Can you ask Priya if she could call the shop at half past 3? ", count: 40)
        #expect(check(said, said) == nil && check(said, said + "And 13.") == .number)
        // Every machine has its own speed, so half the text is timed on the same one. Reading all of it again at every step would take four times as long.
        func grows(_ name: String, _ count: Int, _ body: (Int) -> Void) {
            let half = seconds { body(count / 2) }, full = seconds { body(count) }
            #expect(full < 15 && full < max(0.05, half * 3), "\(name): \(half) and \(full) seconds")
        }
        func digits(_ count: Int) -> StyleRefusal? {
            let digits = String(repeating: "7", count: count)
            return check("the code is " + digits, "The code is " + digits + ".")
        }
        #expect(digits(5_000) == nil)
        grows("digits", 5_000) { _ = digits($0) }
        for run in ["um ", "no wait ", "sorry, ", "ten to "] { grows(run, 2_000) { _ = check(String(repeating: run, count: $0), "We need 12 chairs.") } }
    }

    @Test("Every refusal has one short sentence")
    func notices() {
        for refusal in StyleRefusal.allCases {
            #expect(refusal.notice(style: "Professional").count < 70)
            #expect(StyleRefusal(code: refusal.rawValue) == refusal)
        }
        #expect(StyleRefusal.number.notice(style: "Friendly") == "Kept your words. Friendly changed a number.")
        #expect(GuardVerdict(ok: false, reason: "number").message == "The rewrite changed a number, so your text was left alone.")
        for code in ["already_clean", "too_short", "verbatim", "disabled", "structured_formatting"] { #expect(StyleRefusal(code: code) == nil) }
        #expect(StyleRefusal(code: "polish_rate_limited") == .unavailable)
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
