import Foundation
import Testing
@testable import PersonalFlowContracts

/// Ordinary sentences that cleanup used to damage, or correct cleanup that a guard used to throw away.
@Suite("Speech cleanup")
struct SpeechCleanupTests {
    private func accepts(_ said: String, _ polished: String) -> Bool {
        TextPipeline.protectedWritingLiteralsIntact(source: said, candidate: polished)
            && !TextPipeline.evaluateSemanticInvariant(rawDeterministic: said, polishedCandidate: polished).triggered
    }

    @Test("Correct polish is delivered", arguments: [
        ("meet on tuesday no wait make that wednesday for lunch", "Meet on Wednesday for lunch."),
        ("I don't don't think so", "I don't think so."),
        ("maybe we should go", "Maybe we should go."),
        ("no that's fine", "No, that's fine."),
        ("I don't think so", "I don’t think so."),
        ("I do not think so", "I don't think so."),
        ("open my iphone", "Open my iPhone."),
        ("meet at 5 p.m. today", "Meet at 5 PM today."),
        ("meet at 5pm", "Meet at 5 PM."),
        ("he said hello", "He said \"hello.\""),
        ("let's meet at 3, sorry, at 4 tomorrow afternoon", "Let's meet at 4 tomorrow afternoon."),
        ("we need 3 things 1 the projector 2 the cables 3 the schedule",
         "We need 3 things:\n1. The projector\n2. The cables\n3. The schedule"),
        ("he said \"I'm done\" and left", "He said, \"I'm done,\" and left."),
        ("she asked \"are you coming?\" twice", "She asked, \"Are you coming?\" twice."),
        ("the call is at three thirty", "The call is at 3:30."),
        ("we sold twenty five tickets", "We sold 25 tickets."),
        ("I have 3 dogs", "I have three dogs."),
        ("it costs 45 dollars and 10 percent tax", "It costs $45 and 10% tax."),
        ("take 15 mg twice", "Take 15mg twice."),
        ("take five milligrams tonight", "Take 5 mg tonight."),
        ("take five milligrams tonight", "Take 5 milligrams tonight."),
        ("take 5 mg tonight", "Take five milligrams tonight."),
        ("it is a five milligram tablet", "It is a 5-milligram tablet."),
        ("take five point five mg", "Take 5.5 mg."),
        ("pay twenty five dollars", "Pay $25."),
        ("pay $25", "Pay twenty five dollars."),
        ("it grew ten percent", "It grew 10%."),
        ("meet at three thirty p.m.", "Meet at 3:30 PM."),
        ("it was minus five outside", "It was -5 outside."),
        ("seven minus two is five", "7 minus 2 is 5."),
        ("the balance is negative five dollars", "The balance is -$5."),
        ("the balance is minus $5", "The balance is negative five dollars."),
        ("the balance is -5 dollars", "The balance is $-5."),
        ("it costs $5-$10", "It costs $5 to $10."),
        ("it costs fifty cents", "It costs 50¢."),
        ("give ten units now", "Give 10 units now."),
        ("give five tablets to Al and nine tablets to Bo", "Give 5 tablets to Al and 9 tablets to Bo."),
        ("it's 5 5 mg tablets", "It's five 5 mg tablets."),
        ("take point five mg", "Take .5 mg."),
        ("set a thirty second timer", "Set a 30-second timer."),
        ("visit https://example.com/5grams and bring 5 grams", "Visit https://example.com/5grams and bring 5 g."),
        ("we have five five people", "We have five people."),
        ("testing one two three", "Testing one, two, three."),
        ("send 5 boxes, sorry, I meant 6", "Send 6 boxes."),
        ("first call Bob second email Sue", "1. Call Bob\n2. Email Sue"),
        ("1 um the projector 2 the cables", "1. The projector\n2. The cables"),
        ("1. Buy milk\n2. Call Bob", "- Buy milk\n- Call Bob"),
    ])
    func goodPolish(_ said: String, _ polished: String) { #expect(accepts(said, polished)) }

    @Test("A change of meaning is still rejected", arguments: [
        ("do not send it to the client", "Send it to the client."),
        ("I didn't agree to that", "I did agree to that."),
        ("maybe we should go", "We should go."),
        ("send 5 to Al and 9 to Bo", "Send 9 to Al and 5 to Bo."),
        ("take 15 mg twice", "Take 50 mg twice."),
        ("take 15 mg twice", "Take 15 mcg twice."),
        ("take 5 mg tonight", "Take five tonight."),
        ("take five mg tonight", "Take 5 tonight."),
        ("take five mg tonight", "Take 5 mcg tonight."),
        ("take five point five mg", "Take 5 mg."),
        ("pay five dollars", "Pay 5%."),
        ("pay $5", "Pay five percent."),
        ("pay five", "Pay $5."),
        ("meet at five pm", "Meet at 5 AM."),
        ("it was minus five outside", "It was 5 outside."),
        ("the balance is negative five dollars", "The balance is $5."),
        ("the balance is $5", "The balance is negative five dollars."),
        ("the balance is -$5", "The balance is $5."),
        ("it costs fifty cents", "It costs $50."),
        ("it costs 50 cents", "It costs fifty."),
        ("give 10 units now", "Give ten now."),
        ("give five tablets to Al and nine tablets to Bo", "Give 9 tablets to Al and 5 tablets to Bo."),
        ("give 5 tablets to Al and nine tablets to Bo", "Give nine tablets to Al and 5 tablets to Bo."),
        ("give five to Al and nine to Bo", "Give nine to Al and five to Bo."),
        ("visit https://example.com/5grams", "Visit https://example.com/5g."),
        ("write to 5percent@example.com", "Write to 5%@example.com."),
        ("take 5 mg tonight", "Take five mg and fifty mg tonight."),
        ("take 5mg with no food for 2 days", "Take with no food for 2 days."),
        ("I have 3 dogs, actually, and 4 cats", "I have dogs and 4 cats."),
        ("take 5 mg, sorry, for 2 days", "Take for 2 days."),
        ("take point five mg", "Take 5 mg."),
        ("take one half tablet", "Take 1 tablet."),
        ("two thirds of it", "2 of it."),
        ("it cost five k", "It cost 5."),
        ("see you on the twenty third", "See you on the 20."),
        ("send $5 to Al and 9 to Bo", "Send 9 to Al and $5 to Bo."),
        ("send 5 to Al, 9 to Bo and 5 to Cy", "Send 9 to Al, 5 to Bo and 5 to Cy."),
        ("order 1 red cable and 2 blue cables", "1. Order red cable\n2. Order blue cables"),
        ("I mean $45 for the ticket", "$450 for the ticket."),
        ("meet at 3, sorry, at 4", "Meet at 5."),
        ("sorry I am late with the 5 boxes", "Sorry I am late with the boxes."),
        ("he said \"I'm done\" and left", "He said \"I'm not done\" and left."),
        ("run --dry-run on buildCache", "Run --dry-run on buildcache."),
        ("we talked about the budget and the hiring plan and the office move and the holiday party", "We talked about things."),
    ])
    func badPolish(_ said: String, _ polished: String) { #expect(!accepts(said, polished)) }

    @Test("Ordinary words are not commands", arguments: [
        "The dog sat by me. Scratch that spot behind his ears.",
        "We can go tomorrow. Never mind that it is raining.",
        "I told him to never mind that the food was cold",
        "There is a question mark over the budget",
        "The train came to a full stop.",
        "Remove the exclamation point.",
        "We are in a trial period.",
        "He had colon surgery",
        "Use comma separated values",
        "We launched our new line today",
        "Click each checkbox to continue",
        "Add another bullet point about cost",
        "First, thank you. I'll be back in a second, okay?",
    ])
    func proseSurvives(_ text: String) {
        #expect(TextPipeline.formattedPass(text, vocab: [], smart: true).text == text)
    }

    @Test("Spoken commands still work", arguments: [
        ("Pay $3.50 to Sam, scratch that, pay him four dollars", "pay him four dollars"),
        ("Please select the red one new line then stop", "Please select the red one\nthen stop"),
        ("Are you coming question mark I hope so", "Are you coming? I hope so"),
        ("That is great exclamation point", "That is great!"),
        ("Send it tomorrow period", "Send it tomorrow."),
        ("I told her comma then we left", "I told her, then we left"),
        ("Bring eggs comma milk and bread", "Bring eggs, milk and bread"),
    ])
    func commandsWork(_ said: String, _ expected: String) {
        #expect(TextPipeline.formattedPass(said, vocab: [], smart: true).text == expected)
    }

    @Test("Spoken punctuation alone does not turn polish off")
    func inlinePunctuationStillPolishes() {
        #expect(!TextPipeline.formattedPass("um bring eggs comma milk and bread", vocab: [], smart: true).structured)
        #expect(TextPipeline.formattedPass("Bullet point buy milk", vocab: [], smart: true).structured)
    }

    @Test("The speaker's own opening is kept, the model's is removed")
    func openings() {
        #expect(TextPipeline.cleanDictationOutput("Here's my address: 12 Main St", fallback: "here's my address 12 main st")
                == "Here's my address: 12 Main St")
        #expect(TextPipeline.cleanDictationOutput("Here is the cleaned text: Call Bob.", fallback: "um call bob") == "Call Bob.")
    }

    @Test func numberWords() {
        #expect(SpokenNumbers.spelled(in: "one hundred and five people at ten oh five").map(\.value) == ["105", "10:05"])
        #expect(SpokenNumbers.spelled(in: "two thousand twenty six").map(\.value) == ["2026"])
        #expect(SpokenNumbers.spelled(in: "one two three").map(\.value) == ["1", "2", "3"])
    }

    /// A stuck recognizer repeats itself. The number got too large and the app closed.
    @Test("A number that is said over and over is no number", arguments: ["one hundred", "twelve hundred", "nine hundred thousand", "ninety nine thousand", "one million", "nineteen hundred million", "one hundred and", "minus one hundred"])
    func numbersSaidOverAndOver(_ words: String) {
        for count in [9, 10, 11, 40, 400] {
            let text = Array(repeating: words, count: count).joined(separator: " ")
            #expect(!SpokenNumbers.spelled(in: text).isEmpty)
            #expect(!TextPipeline.evaluatePolish(source: text, candidate: text, structured: false).triggered, "\(count) times")
            // Another number is still a change.
            #expect(count > 50 || StyleGuard.refusal(source: text, candidate: "eight " + text, freedom: .reword) != nil, "\(count) times")
        }
    }
}
