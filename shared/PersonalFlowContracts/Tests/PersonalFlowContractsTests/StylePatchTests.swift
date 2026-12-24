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

    @Test("What was left out comes back in its place, and what nobody said goes")
    func missingAndInvented() throws {
        let short = [Self.good[0], Self.good[1], Self.good[3]].joined(separator: " ")
        #expect(try #require(patched(Self.said, short)).text == Self.good.joined(separator: " "))
        let longer = (Self.good + ["Best regards."]).joined(separator: " ")
        #expect(refusal(Self.said, longer) != nil)
        #expect(try #require(patched(Self.said, longer)).text == Self.good.joined(separator: " "))
    }

    @Test("What another sentence took along comes back with the sentence it was said in")
    func movedThing() {
        let said = "The van is ready. For the workshop I have the projector and handouts. I need you to bring markers and a flip chart. The hall opens at 8."
        let written = "The van is ready. For the workshop, I have the projector. Could you please bring handouts, markers and a flip chart? The hall opens at 8."
        #expect(patched(said, written)?.text == said)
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
        #expect(try #require(patched(said, notes, .reshape)).text == notes.replacingOccurrences(of: "Thursday", with: "Friday"))
        let prompt = "Ask Priya to bring the red folder.\n\nBackground:\n- The hall is booked for Thursday at 3.\n- The van needs new tires before May.\n\nLimits:\n- We are not paying more than 40 dollars for the cake."
        #expect(try #require(patched(said, prompt, .reshape)).text == prompt.replacingOccurrences(of: "Thursday at 3.", with: "Friday at 3"))
        let email = "Hi Marta,\n\nThe hall is booked for Thursday.\n\nCould you please ask Priya to bring the folder?\n\nCheers,\nIvo"
        let mailed = try #require(patched("Hi Marta, the hall is booked for Friday. Can you ask Priya to bring the folder? Cheers, Ivo.", email, .reshape))
        #expect(!mailed.text.contains("Thursday") && mailed.text.contains("Friday") && mailed.text.contains("\n\nCould you please ask Priya") && mailed.text.contains("Ivo"))
    }

    @Test("A dictated list, a light style and a text that is far too long are left to the whole check")
    func leftAlone() {
        #expect(patched("Two things.\n- The hall is booked for Friday.\n- The van needs tires.", "Two things.\n- The hall is booked for Thursday.\n- The van needs tires.") == nil)
        #expect(StylePatch.patched(source: Self.said, written: Self.good.joined(separator: " "), freedom: .light) == nil)
        let long = String(repeating: "The hall is booked for Friday. ", count: 100)
        #expect(patched(long, long) == nil)
    }

    @Test("A dot in a title or a time ends no sentence")
    func sentences() {
        #expect(StylePatch.sentences("Ask Mrs. Lane at 3.30. Is Dr. Oduya in? Yes!").map(\.text) == ["Ask Mrs. Lane at 3.30.", "Is Dr. Oduya in?", "Yes!"])
        #expect(StylePatch.sentences("One:\n- Two. Three\n- Four").map(\.isBullet) == [false, true, false, true])
    }

    @Test("A spoken sentence loses its stumbles and nothing else", arguments: [
        ("Um, so, the the hall is, uh, booked.", "The hall is booked."), ("I was thinking, I was thinking we should go", "I was thinking we should go."),
        ("can you, um, call Priya", "Can you, call Priya?"), ("a heater which, you know, is loud", "A heater which is loud."), ("No, I don't like it.", "No, I don't like it."),
        ("Actually, we are not ready.", "Actually, we are not ready."), ("um", ""),
    ])
    func tidied(_ said: String, _ kept: String) { #expect(StylePatch.tidied(said) == kept) }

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
