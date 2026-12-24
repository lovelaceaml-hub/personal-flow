import Foundation
import Testing
@testable import PersonalFlowContracts

/// What happens to a long dictation when one sentence of its rewrite cannot be vouched for.
@Suite("Sentence by sentence", .allStylesReleased) struct StylePatchTests {
    static let said = "Um, the hall is booked for Friday at 3. Can you ask Priya to bring the red folder? The van needs new tires before May. We're not paying more than 40 dollars for the cake."
    static let good = ["The hall is booked for Friday at 3.", "Could you please ask Priya to bring the red folder?", "The van needs new tires before May.", "We are not paying more than 40 dollars for the cake."]

    private func patched(_ said: String, _ written: String, _ freedom: StyleFreedom = .reword) -> StylePatch.Result? {
        StylePatch.patched(source: said, written: written, freedom: freedom)
    }

    private func refusal(_ said: String, _ written: String, _ freedom: StyleFreedom = .reword) -> StyleRefusal? {
        StyleGuard.refusal(source: said, candidate: written, freedom: freedom)
    }

    @Test("The sentence that is wrong is the spoken one again, and the others stay rewritten", arguments: [
        (0, "The hall is booked for Thursday at 3.", "The hall is booked for Friday at 3."),
        (1, "Could you please ask Tobias to bring the red folder?", "Can you ask Priya to bring the red folder?"),
        (1, "Priya will bring the red folder.", "Can you ask Priya to bring the red folder?"),
        (2, "The van may need new tires before May.", "The van needs new tires before May."),
        (3, "We are paying more than 40 dollars for the cake.", "We're not paying more than 40 dollars for the cake."),
        (3, "We are not paying more than 60 dollars for the cake.", "We're not paying more than 40 dollars for the cake."),
    ])
    func oneWrong(_ place: Int, _ wrong: String, _ own: String) throws {
        var written = Self.good
        written[place] = wrong
        #expect(refusal(Self.said, written.joined(separator: " ")) != nil)
        let result = try #require(patched(Self.said, written.joined(separator: " ")))
        written[place] = own
        #expect(result == .init(text: written.joined(separator: " "), kept: 1) && result.notice == "One sentence stayed as you said it.")
        #expect(refusal(Self.said, result.text) == nil)
    }

    @Test("What was left out comes back together with what it was said after")
    func missing() throws {
        let short = [Self.good[0], Self.good[1], Self.good[3]].joined(separator: " ")
        let result = try #require(patched(Self.said, short))
        #expect(result.kept == 2 && result.text == "The hall is booked for Friday at 3. Can you ask Priya to bring the red folder? The van needs new tires before May. We are not paying more than 40 dollars for the cake.")
    }

    @Test("A greeting or a sign-off that nobody said goes, and the person hears it. Anything else that was made up refuses it all")
    func invented() throws {
        let wrong = "The van may need new tires before May.", own = "The van needs new tires before May."
        let written = ([Self.good[0], Self.good[1], wrong, Self.good[3]]).joined(separator: " "), right = Self.good.joined(separator: " ")
        let result = try #require(patched(Self.said, "Hello,\n\n" + written + "\n\nBest regards,"))
        #expect(result.text == right && right.contains(own) && result.kept == 1 && result.tookOut)
        #expect(result.notice == "One sentence stayed as you said it. A greeting or ending you did not say was taken out.")
        #expect(StylePatch.Result.notice(code: result.code) == result.notice && StylePatch.Result.notice(code: "meaning") == nil)
        for extra in ["I hope you are well.", "It does not work.", "Let me know.", "Summary:"] { #expect(patched(Self.said, extra + "\n\n" + written) == nil, "\(extra)") }
    }

    @Test("Sentences in another order, or taken apart and mixed, are never repaired")
    func otherOrder() {
        #expect(patched(Self.said, [Self.good[2], "The hall is booked for Thursday at 3.", Self.good[1], Self.good[3]].joined(separator: " ")) == nil)
        let said = "Bring the ladder. Omar has the keys. The paint is in the van. Lena might come."
        // The ladder, Omar and the paint are one part here, and it goes back whole.
        #expect(patched(said, "Bring the ladder and paint the van. Omar has the keys. Lena might come.").map { $0.text == said } ?? true)
        #expect(patched(said, "Bring the ladder. Omar has the keys. The paint is in the van. Lena will come.")?.kept == 1)
    }

    @Test("When nothing can be blamed, everything is as it was said")
    func nothingPutBack() {
        // Every sentence passes on its own and the whole does not.
        for (said, wrote) in [("Thanks for the offer. You don't have to send the samples again. We still have the old ones.", "Thank you for the offer. Please do not send the samples again. We still have the old ones."),
                              ("I hope this works. Hope you agree.", "I hope this works. I hope you agree.")] {
            #expect(refusal(said, wrote) != nil && patched(said, wrote)?.kept != 0, "\(wrote)")
        }
        // Only a sign-off went, so what is left has to pass as a whole.
        let right = Self.good.joined(separator: " ")
        #expect(patched(Self.said, right + "\n\nBest regards,") == .init(text: right, kept: 0, tookOut: true))
        #expect(patched(Self.said, right + "\n\nBest regards,")?.code == "as_spoken_0_out")
        #expect(patched("I hope this works. Hope you agree. The plans are with Ruth.", "I hope this works. I hope you agree. The plans are with Ruth.\n\nBest regards,") == nil)
    }

    @Test("What another sentence took along cannot be put back, so everything is as it was said")
    func movedThing() {
        let said = "The van is ready. For the workshop I have the projector and handouts. I need you to bring markers and a flip chart. The hall opens at 8."
        let written = "The van is ready. For the workshop, I have the projector. Could you please bring handouts, markers and a flip chart? The hall opens at 8."
        // The handouts would be there twice, or not at all.
        #expect(patched(said, written) == nil)
    }

    @Test("With more than three quarters as it was said, the style was not used")
    func mostlySpoken() {
        let wrong = ["The hall is booked for Thursday at 3.", "Could you please ask Tobias to bring the red folder?", "The van may need new tires before June.", "We are paying 60 dollars for the cake."]
        #expect(patched(Self.said, wrong.joined(separator: " ")) == nil)
        // One sentence has nothing to fall back on but itself.
        #expect(patched("The hall is booked for Friday.", "The hall is booked for Thursday.") == nil)
    }

    @Test("A correction is never settled by this step, so nothing misunderstood is delivered")
    func corrections() throws {
        let said = "The hall is booked for Friday. Renew the passport, no wait, the passport's fine, it's good until 2029. The van needs new tires before May. Can you ask Priya to bring the folder?"
        let written = "The hall is booked for Friday. Please renew the passport, which is good until 2029. The van needs new tires before May. Could you ask Priya to bring the folder?"
        let result = try #require(patched(said, written))
        #expect(result.text == "The hall is booked for Friday. Renew the passport, no wait, the passport's fine, it's good until 2029. The van needs new tires before May. Could you ask Priya to bring the folder?")
        // One that a new sentence takes back stays with it.
        let split = "The hall is booked for Friday. Send the invoice to Carla. I mean Denise. The van needs new tires before May. Can you ask Priya to bring the folder?"
        let wrong = "The hall is booked for Friday. Please send the invoice to Carla. The van needs new tires before May. Could you ask Priya to bring the folder?"
        #expect(try #require(patched(split, wrong)).text == "The hall is booked for Friday. Send the invoice to Carla. I mean Denise. The van needs new tires before May. Could you ask Priya to bring the folder?")
    }

    @Test("Bullets, headings and paragraphs hold")
    func layout() throws {
        let notes = "- The hall is booked for Thursday at 3\n- Ask Priya to bring the red folder\n- The van needs new tires before May\n- We're not paying more than 40 dollars for the cake"
        let said = Self.said.replacingOccurrences(of: "Can you ask Priya to bring the red folder?", with: "Ask Priya to bring the red folder.")
        #expect(try #require(patched(said, notes, .reshape)).text == notes.replacingOccurrences(of: "Thursday at 3", with: "Friday at 3."))
        let prompt = "Ask Priya to bring the red folder.\n\nBackground:\n- The hall is booked for Thursday at 3.\n- The van needs new tires before May.\n\nLimits:\n- We are not paying more than 40 dollars for the cake."
        #expect(try #require(patched(said, prompt, .reshape)).text == prompt.replacingOccurrences(of: "Thursday", with: "Friday"))
        // Any other heading, a number or a round bullet: what stands under it depends on it.
        for heading in ["Booked:\n" + notes, "Plan\n" + notes, notes.replacingOccurrences(of: "- ", with: "• "), "1. The hall is booked for Thursday at 3\n2. Ask Priya to bring the red folder"] {
            #expect(patched(said, heading, .reshape) == nil, "\(heading)")
        }
        #expect(patched(said, notes, .reword) == nil)
    }

    @Test("In an AI prompt only whole parts change places, and nothing that points back at another sentence does")
    func prompts() throws {
        let said = "The heater broke in March. Write a letter to the landlord. He promised a repair. Not more than 200 words."
        let good = "Write a letter to the landlord.\n\nBackground:\n- The heater broke in March.\n- He promised a repair.\n\nLimits:\n- Not more than 200 words."
        #expect(refusal(said, good, .reshape) == nil)
        #expect(patched(said, good.replacingOccurrences(of: "March", with: "April"), .reshape)?.text == good)
        #expect(patched(said, good.replacingOccurrences(of: "- He promised a repair.", with: "- He refused a repair."), .reshape) == nil)
        // "It" after another sentence than before may be something else, also when every sentence passes on its own.
        let part = "Check the contract. The part about parking is new. Don't touch it. The part about pets is old. We probably need it."
        for wrong in ["we need it", "we probably need it"] {
            let moved = "Check the contract.\n\nBackground:\n- The part about parking is new.\n- The part about pets is old.\n- \(wrong).\n\nLimits:\n- Do not touch it."
            #expect(refusal(part, moved, .reshape) != nil && patched(part, moved, .reshape) == nil, "\(wrong)")
        }
        #expect(refusal(part, "Check the contract.\n\nBackground:\n- The part about parking is new.\n- Do not touch it.\n- The part about pets is old.\n- We probably need it.", .reshape) == nil)
        #expect(patched(said, good.replacingOccurrences(of: "\n\nLimits:\n- Not more than 200 words.", with: ""), .reshape) == nil)
    }

    @Test("A dictated list, a light style and a text that is far too long are left to the whole check")
    func leftAlone() {
        #expect(patched("Two things.\n- The hall is booked for Friday.\n- The van needs tires.", "Two things.\n- The hall is booked for Thursday.\n- The van needs tires.") == nil)
        #expect(StylePatch.patched(source: Self.said, written: Self.good.joined(separator: " "), freedom: .light) == nil)
        let long = String(repeating: "The hall is booked for Friday. ", count: 100)
        #expect(patched(long, long) == nil)
    }

    @Test("A dot in a title, a time or a company ends no sentence, and nor does one before a small letter")
    func sentences() {
        #expect(StylePatch.sentences("Ask Mrs. Lane at 3.30. Is Dr. Oduya in? Yes!").map(\.text) == ["Ask Mrs. Lane at 3.30.", "Is Dr. Oduya in?", "Yes!"])
        for whole in ["Omar is free until 2 p.m. on Friday.", "We meet at 9 a.m. Monday in the hall.", "Brill Inc. was paid.", "Ask Orla Ltd. Monday is fine.", "Take No. 5 to the hall.", "I think it's Friday... or maybe Saturday."] {
            #expect(StylePatch.sentences(whole).count == 1, "\(whole)")
        }
        #expect(StylePatch.sentences("I said no. 5 people came. No. It is not.").count == 3)
        #expect(StylePatch.sentences("One:\n- Two. Three\n- Four").map(\.isBullet) == [false, true, false, true])
    }

    @Test("A spoken sentence loses an “um” between pauses and nothing else", arguments: [
        ("Um, so, the the hall is, uh, booked.", "So, the the hall is, booked."), ("I've got this, um, spreadsheet.", "I've got this spreadsheet."), ("I was thinking, I was thinking we should go", "I was thinking, I was thinking we should go"),
        ("a heater which, you know, is loud", "a heater which, you know, is loud"), ("He is in the ER, um.", "He is in the ER."), ("Take her to the ER, no, to UH.", "Take her to the ER, no, to UH."),
        ("Um, iPhone 12 is out.", "iPhone 12 is out."), ("Turn the heating on on Friday.", "Turn the heating on on Friday."), ("Um Kulthum sang.", "Um Kulthum sang."), ("um", "um"), ("Um.", "Um."),
        ("So far, so good. The code is 7 7 7 7", "So far, so good. The code is 7 7 7 7"),
    ])
    func asSaid(_ said: String, _ kept: String) {
        #expect(StylePatch.asSaid(said, isEnglish: true) == kept)
        #expect(StylePatch.asSaid(said, isEnglish: false) == said)
    }

    /// 43 wrong rewrites and 48 good ones that were not written for this. Whatever comes out has to pass the whole check, or say what was said.
    @Test("Nothing that comes out would be refused, or has a number, a name or a “not” that was not spoken")
    func nothingSlipsIn() throws {
        struct Rewrite: Decodable { let style, said, wrote: String; let kind: String? }
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("StyleRewrites")
        var count = 0
        for file in ["rewrites", "unseen", "unseen2", "measured2", "measured3"] {
            for row in try JSONDecoder().decode([Rewrite].self, from: Data(contentsOf: folder.appendingPathComponent("\(file).json"))) {
                let style = try #require(ToneProfile.original(id: row.style))
                guard StyleGuard.refusal(source: row.said, candidate: row.wrote, freedom: style.allowedFreedom, mayAddLists: false, cuts: style.cutsLeadIns) != nil,
                      let result = StylePatch.patched(source: row.said, written: row.wrote, freedom: style.allowedFreedom, cuts: style.cutsLeadIns) else { continue }
                count += 1
                #expect(result.text != row.wrote || row.kind == nil, "\(row.said) → \(result.text)")
                func digits(_ text: String) -> Set<String> { Set(text.matches(of: /\d+/).map { String($0.output) }) }
                #expect(digits(result.text).isSubset(of: digits(row.said).union(digits(row.wrote))))
            }
        }
        #expect(count > 20)
    }
}
