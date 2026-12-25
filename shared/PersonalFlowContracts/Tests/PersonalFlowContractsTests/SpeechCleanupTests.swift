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
        ("I don't, I don't think we need the van", "I don't think we need the van."),
        ("No. No. No. Leave it", "No. Leave it."),
        ("I'm not, um, I'm not sure", "I'm not sure."),
        ("Let's do Tuesday. Wait, no, Wednesday.", "Let's do Wednesday."),
        ("Let's order soup. Actually, no, let's order tacos.", "Let's order tacos."),
        ("Let's meet at 5, sorry, 6 PM.", "Let's meet at 6 PM."),
        ("Order 5 chairs. Sorry. Order 6 chairs.", "Order 6 chairs."),
        ("Meet at 3, wait, at 4.", "Meet at 4."),
        ("It is on December 5th, I mean, December 6th.", "It is on December 6th."),
        ("Send it to Dana on Monday, sorry, Ann on Friday, I mean, to Omar on Sunday please.", "Send it to Omar on Sunday, please."),
        ("We meet at 04:00 PM.", "We meet at 4 PM."), ("We meet at 4:00.", "We meet at 4."), ("We meet at 4 o'clock.", "We meet at 4:00."),
        ("It is due July 3rd.", "It is due July 3."), ("It is due on the twenty third.", "It is due on the 23rd."), ("It is on the third floor.", "It is on the 3rd floor."),
        ("We raised 1.2 million dollars.", "We raised $1.2 million."), ("It is 10 to 12 dollars.", "It is $10 to $12."), ("It costs a thousand dollars.", "It costs $1,000."),
        ("We need a hundred people.", "We need 100 people."), ("Come at half past four.", "Come at 4:30."), ("It ends in twenty twenty six.", "It ends in 2026."),
        ("The code is 4 0 1 7.", "The code is 4017."), ("Call 5550142.", "Call 555-0142."), ("It is in room B 12.", "It is in room B12."), ("The Q 3 plan", "The Q3 plan."),
        ("It costs $84.00.", "It costs $84."), ("We sold 3 thousand.", "We sold 3,000."),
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
        ("I don't, I don't think we need the van", "I think we need the van."),
        ("Do not call the hall and do not lock the door.", "Do not call the hall and lock the door."),
        ("Meet on Monday, no wait, Tuesday. Bring 40 plates and do not call the hall.", "Meet on Tuesday. Bring plates and call the hall."),
        ("Send 40 to Omar and 60 to Lena, no wait, on Friday.", "Send 60 to Omar and 40 to Lena on Friday."),
        ("Bring 12 chairs. Can you make that call today?", "Bring chairs. Can you make that call today?"),
        ("Do not order the paint. Never mind the rain.", "Order the paint. Never mind the rain."),
        ("I am sorry we lost 12 seats.", "I am sorry we lost seats."), ("It actually costs 30.", "It costs."),
        ("We need 12 chairs. I mean, it is a big party.", "We need chairs. It is a big party."),
        ("Do not call the hall. Actually, I will be late.", "Call the hall. I will be late."),
        ("Do not order the paint yet, sorry, I was busy.", "Order the paint yet, sorry, I was busy."),
        ("Meet at 5, sorry, at 6, and bring 5 chairs.", "Meet at 6 and bring chairs."),
        ("Bring 15 chairs.", "Bring 50 chairs."), ("We meet at 4:30.", "We meet at 4:45."), ("We meet at 4:00 AM.", "We meet at 4 PM."), ("Take 1.5 pills.", "Take 15 pills."),
        ("It costs $84.00.", "It costs $8400."), ("It is due July 3rd.", "It is due July 23."), ("Wait a second.", "Wait 3."),
        ("sorry I am late with the 5 boxes", "Sorry I am late with the boxes."),
        ("he said \"I'm done\" and left", "He said \"I'm not done\" and left."),
        ("run --dry-run on buildCache", "Run --dry-run on buildcache."),
        ("we talked about the budget and the hiring plan and the office move and the holiday party", "We talked about things."),
    ])
    func badPolish(_ said: String, _ polished: String) { #expect(!accepts(said, polished)) }

    /// Made up. Deepgram ends a sentence after each word of a correction.
    private static let bakery = """
        So tomorrow we we load the van at four thirty, and you know, the tables go in first. Tell Priya to park behind the library. No. Wait. \
        Behind the bakery. She does not have a key, and maybe the gate is locked.
        """
    private static let bakeryClean = """
        So tomorrow we load the van at 4:30, and the tables go in first. Tell Priya to park behind the bakery. She does not have a key, and maybe the gate is locked.
        """

    @Test("A correction is one, whatever marks and capitals the recognizer gave it", arguments: [
        "No. Wait. Behind", "No, wait, behind", "No, wait. Behind", "no... wait, behind", "no… wait behind", "no wait behind", "No - wait, behind",
        "No. Wait, behind", "Wait, no. Behind", "Wait. No. Behind", "wait no behind", "Oh wait, no, behind", "Actually, no. Behind", "actually no, behind", "No. No. Wait. Behind",
        "No. Make that behind", "Never mind. Behind", "Strike that. Behind",
    ])
    func corrections(_ phrase: String) {
        #expect(SpokenCorrection.isIn(phrase + " the bakery."))
        #expect(accepts("Tell Priya to park behind the library. \(phrase) the bakery.", "Tell Priya to park behind the bakery."))
        #expect(accepts("The van leaves at 7. \(phrase) the 9 o'clock bus.", "The van leaves behind the 9 o'clock bus."))
        #expect(TextPipeline.shouldSkipPolish("Park at the library. \(phrase) the bakery.", tone: nil) == nil)
    }

    @Test("An answer and a request to wait take nothing back", arguments: [
        "Did she call? No. Tell her to come.", "Did she call? No. Wait for her.", "No. Wait until Friday.", "Do not wait. Go ahead.", "Don't wait, go ahead.",
        "Is it ready? Actually, no.", "There are actually no seats.", "Should we wait? No. Send it.", "Please wait. No dogs in here.", "We can wait no longer.",
        "There's no wait at the clinic.", "There is no wait. Come in.", "She said no. Wait, what?", "We can't wait. No, really.", "The no wait times board is up.",
    ])
    func noCorrection(_ said: String) {
        #expect(!SpokenCorrection.isIn(said))
        for word in ["No", "no", "not", "Don't"] {
            guard let range = said.range(of: "\\b\(word)\\b[.,]? ?", options: .regularExpression) else { continue }
            #expect(!accepts(said, said.replacingCharacters(in: range, with: "")), "\(word)")
        }
    }

    @Test("A cleanup that resolves a correction written as sentences is used")
    func correctionInAParagraph() {
        #expect(accepts(Self.bakery, Self.bakeryClean))
        #expect(accepts(Self.bakery.replacing("four thirty", with: "04:30"), Self.bakeryClean))
        // The correction says nothing about the rest.
        #expect(!accepts(Self.bakery, Self.bakeryClean.replacing("does not have", with: "has")))
        #expect(!accepts(Self.bakery, Self.bakeryClean.replacing("maybe ", with: "")))
        #expect(!accepts(Self.bakery, Self.bakeryClean.replacing(" at 4:30", with: " at 4:50")))
        #expect(!accepts(Self.bakery + " Bring 40 chairs.", Self.bakeryClean + " Bring chairs."))
        #expect(!accepts("Bring 40 chairs. Lock the gate. Feed the cat. Meet at 3. No. Wait. At 4.", "Bring chairs. Lock the gate. Feed the cat. Meet at 4."))
        #expect(accepts("The hall costs $300. That is with tax. No. Wait. It costs $350.", "The hall costs $350, with tax."))
    }

    @Test("A mistake of the service is not taken for a correction", arguments: [
        // Numbers that changed places.
        ("Dana gets 5 boxes and Omar gets 9 boxes.", "Dana gets 9 boxes and Omar gets 5 boxes."),
        ("On Monday we meet at 3, and on Tuesday we meet at 5.", "On Monday we meet at 5, and on Tuesday we meet at 3."),
        ("Rent goes from $900 to $950 in March.", "Rent goes from $950 to $900 in March."), ("Move the meeting from 3 to 5 on Friday.", "Move the meeting from 5 to 3 on Friday."),
        ("Dana works from 9 to 5.", "Dana works from 5 to 9."), ("The price went from 40 to 60 dollars last week.", "The price went from 60 to 40 dollars last week."),
        // Only the day or the name was corrected, and "not" stays.
        ("Dana is not coming on Friday, sorry, Saturday.", "Dana is coming on Saturday."), ("Don't send the invoice to Dana, sorry, Omar.", "Send the invoice to Omar."),
        ("We can't meet Dana on Monday, I mean Tuesday.", "We can meet Dana on Tuesday."), ("Please don't pay Dana, sorry, Omar, more than $50.", "Please pay Omar more than $50."),
        ("We never got the keys from Omar, sorry.", "We got the keys."), ("Do not park at the gate. Meet at 4. No. Wait. At 5.", "Park at the gate. Meet at 5."),
        ("Do not call the hall on Monday, no wait, Tuesday.", "Call the hall on Tuesday."), ("I might not need the van on Friday, actually Saturday.", "I need the van on Saturday."),
        // Here "wait" is something to do.
        ("Boil it for 10 minutes, wait 5 minutes, then serve.", "Boil it, wait 5 minutes, then serve."), ("Heat the oven to 200, wait 10 minutes, then bake.", "Heat the oven, wait 10 minutes, then bake."),
        // A date or a floor does not stand in for an amount.
        ("Bring 4 chairs on July 4th, please.", "Bring chairs on July 4th, please."), ("Order 6 boxes before 6:00 today.", "Order boxes before 6:00 today."),
        ("Bring 4 chairs to the fourth floor.", "Bring chairs to the fourth floor."), ("I will not. Not today.", "I will. Not today."),
        ("Dana gets 5 boxes and Omar gets, you know, 9 boxes.", "Dana gets 9 boxes and Omar gets 5 boxes."),
        // The speaker ended on "don't".
        ("Call the hall, sorry, don't call the hall.", "Call the hall."), ("Lock the back door, actually no, don't lock the back door.", "Lock the back door."),
        ("Ruben is coming on Friday, sorry, not coming on Friday.", "Ruben is coming on Friday."), ("Order the paint. Scratch that. Don't order the paint.", "Order the paint."),
        // This is not the month.
        ("This may be the wrong key.", "This is the wrong key."), ("This is the right road.", "This may be the right road."), ("I think this may hurt the plants.", "I think this will hurt the plants."),
        // An apology or a reason takes nothing back.
        ("I can't come on Friday, sorry, I have to work.", "I have to work."), ("We can't take the van, sorry, it's still in the shop.", "It's still in the shop."),
        ("I can't come on Friday, sorry, can you come on Saturday?", "Can you come on Saturday?"),
        // Neither does a plain "no".
        ("Yeah we're gonna need 12 chairs, no tables.", "We're going to need 12 chairs and tables."), ("Yeah Lena wants pizza, no onions.", "Lena wants pizza and onions."),
        ("Yeah the room is ready. No smoking inside. We open at 5.", "The room is ready. Smoking inside. We open at 5."),
        ("Alright, no class on Friday.", "Class on Friday."), ("Hey everyone, no meeting today, see you on Monday.", "Meeting today, see you on Monday."),
        ("Yeah, no rain on Saturday.", "Rain on Saturday."), ("Lena's place is kinda small, no pets allowed.", "Lena's place is small, pets allowed."),
        ("Dinner's at seven, no gifts.", "Dinner is at 7, gifts."),
        // What a second reader found, each with "no", "not" or "maybe" lost.
        ("Okay guys, no phones at the table tonight.", "Phones at the table tonight."), ("Alright, no need to call me back.", "Need to call me back."),
        ("We need 12 chair, no table.", "We need 12 chairs, table."), ("I wanna order the soup, no cream, and 2 salads.", "I want to order the soup, cream, and 2 salads."),
        ("He's gonna drive us home, no charge.", "He's going to drive us home and charge."), ("Hey I'm gonna come by tomorrow, no need to cook.", "I'm going to come by tomorrow, need to cook."),
        ("The class is Wednesdays, no Friday class in July.", "The class is on Wednesday, Friday class in July."), ("Trash goes out Tuesday, no Thursday pickup.", "Trash goes out on Tuesdays, Thursday pickup."),
        ("The table seats six, no eight year olds please.", "The table seats 6, 8 year olds please."), ("It's ten dollars, no five dollar bills please.", "It's $10, $5 bills please."),
        ("We need 12 chairs, no 14.", "We need chairs, 14."), ("I don't have the keys, sorry, I left them with Omar.", "I left them with Omar."),
        ("You don't need to come early, actually, you can come at 7.", "You can come at 7."), ("I don't know if Lena is free, I mean, she works on Friday.", "She works on Friday."),
        ("Don't wait for me, sorry, I'm running late.", "I'm running late."), ("I can't Friday, sorry, I'm in Reno until Sunday.", "I'm in Reno until Sunday."),
        ("I didn't call Omar, sorry, I will call him tonight.", "I will call him tonight."), ("We're not open on Sunday, sorry, we open again on Monday at 9.", "We open again on Monday at 9."),
        ("I don't drink coffee, sorry, I only drink tea.", "I only drink tea."), ("Maybe I'll paint it, I mean, I'll paint the door for sure.", "I'll paint the door for sure."),
        ("Bring 4 cakes. Lena is coming at 6, wait no, at 7.", "Bring cakes. Lena is coming at 7."), ("Don't call Lena. Call Omar at 5. Oh never mind, I'll call him.", "Call Lena. I'll call Omar."),
        // Good ones, and refused all the same: only "no wait", "make that" and their like excuse a lost "no" or "not".
        // The spoken words are pasted then. After "sorry", one mistake would say the opposite.
        ("Send it to Omar. No, sorry, to Lena.", "Send it to Lena."), ("I can't come on Monday, sorry, I can't come on Tuesday.", "I can't come on Tuesday."),
        ("We can't meet Tuesday, sorry, we can meet Wednesday.", "We can meet Wednesday."), ("Do not call the hall, I mean, call the hall.", "Call the hall."),
        ("The last 30 days, no, sorry, the last 90.", "The last 90 days."), ("It costs ten dollars, no, make it twelve.", "It costs $12."),
        ("Let's meet on Friday, no Saturday.", "Let's meet on Saturday."), ("The rent is 900, no 950.", "The rent is 950."),
        ("I want the soup, no, the salad.", "I want the salad."), ("We're not meeting at 3, sorry, um, we're meeting at 4.", "We're meeting at 4."),
        ("I can't come on Friday, sorry, well, I can come on Friday after 6.", "I can come on Friday after 6."), ("Please tell her not to come Tuesday, sorry, not to come Wednesday.", "Please tell her not to come Wednesday."),
        ("The party is not Tuesday, sorry, it's Wednesday.", "The party is Wednesday."),
        ("I called at 9am, no one picked up.", "I called at 9 AM and someone picked up."), ("We waited till five. No one showed up.", "We waited until 5. Someone showed up."),
        ("We invited thirty, no one came.", "We invited 30, and one came."),
        // A correction says nothing about the sentence before.
        ("Bring 12 chairs. Dinner is at 6. Uh strike that, 7.", "Bring chairs. Dinner is at 7."),
        ("Order 12 lamps. The hall is booked on Friday, actually no, Saturday.", "Order lamps. The hall is booked on Saturday."),
        ("We need 30 plates. Dinner is at 6. Wait, no, 7.", "We need plates. Dinner is at 7."),
        // One part was replaced, and "not" belongs to the rest.
        ("The room is not for Lena, sorry, Ruben and his team.", "The room is for Ruben and his team."), ("It is not for Lena, I mean Ruben, the new guy.", "It is for Ruben, the new guy."),
        ("It might be the pump, I mean the old water filter.", "It is the old water filter."), ("Don't pay Lena, I mean Ruben, before I pay the rent.", "Pay Ruben before I pay the rent."),
    ])
    func mistakesOfTheService(_ said: String, _ written: String) { #expect(!accepts(said, written)) }

    @Test("An amount beside a correction stays, or another one stands for it", arguments: [
        ("Bring 12 chairs on Friday, PHRASE, on Saturday.", "Bring 12 chairs on Saturday.", "Bring chairs on Saturday."),
        ("Pick up 3 cakes from Lena, PHRASE, from Omar.", "Pick up 3 cakes from Omar.", "Pick up cakes from Omar."),
        ("Pay Ruben 40 dollars on Monday, PHRASE, on Tuesday.", "Pay Ruben $40 on Tuesday.", "Pay Ruben on Tuesday."),
        ("Pay Ruben 40 dollars, PHRASE, pay Omar 40 dollars.", "Pay Omar $40.", "Pay Omar."),
        ("Give Omar 2 pills at noon, PHRASE, at 1.", "Give Omar 2 pills at 1.", "Give Omar pills at 1."),
        ("The van leaves at 7 on Friday, PHRASE, on Saturday.", "The van leaves at 7 on Saturday.", "The van leaves on Saturday."),
        ("The rent is $900 before 9 on Monday, PHRASE, before 10 on Monday.", "The rent is $900 before 10 on Monday.", "The rent is due before 10 on Monday."),
        ("Bring 12 chairs, PHRASE, 14.", "Bring 14 chairs.", "Bring chairs."),
        ("We meet from 3 to 5, PHRASE, from 4 to 6.", "We meet from 4 to 6.", "We meet from 4."),
        ("Let's meet at 3, PHRASE, let's do Friday.", "Let's do Friday.", "Let's meet."),
        ("I'll bring 5 chairs, PHRASE, I'll bring the table.", "I'll bring the table.", "I'll bring chairs and the table."),
    ])
    func amountsBesideCorrections(_ said: String, _ good: String, _ lost: String) {
        for phrase in ["no wait", "wait no", "actually no", "scratch that"] {
            let said = said.replacing("PHRASE", with: phrase)
            #expect(accepts(said, good))
            #expect(!accepts(said, lost))
        }
    }

    @Test("Two numbered things are not a correction", arguments: [
        ("Room 12 is booked, sorry, room 14 is free.", "Room 14 is free."), ("Gate 4 is closed, actually gate 5 is open.", "Gate 5 is open."),
        ("Bring 5 chairs on July 4th, sorry, July 5th.", "Bring chairs on July 5th."),
    ])
    func twoNumberedThings(_ said: String, _ written: String) {
        #expect(!accepts(said, written))
        #expect(accepts(said, said))
    }

    @Test("What was really taken back may go", arguments: [
        ("Dana is not coming on Friday, sorry, Saturday.", "Dana is not coming on Saturday."), ("Bring 4 chairs on July 4th, please.", "Please bring four chairs on July 4."),
        ("We need 3 people on the third floor.", "We need three people on the 3rd floor."), ("Meet at 4:00, not 4:30.", "Meet at 4, not 4:30."),
        ("Come on May 3rd with 3 cakes, sorry, 5 cakes.", "Come on May 3rd with 5 cakes."), ("Come on May 3rd, sorry, May 5th, with 3 cakes.", "Come on May 5th with 3 cakes."),
        ("The 3rd floor needs 3 chairs.", "The third floor needs 3 chairs."),
        ("Meet at half past 4 on the 4th.", "Meet at 4:30 on the 4th."), ("The code is 3 0 1 7 for the third floor.", "The code is 3017 for the third floor."),
        ("Delete the last page, actually no, not delete, just move it to the end.", "Move the last page to the end."),
    ])
    func takenBackForReal(_ said: String, _ written: String) { #expect(accepts(said, written)) }

    @Test("A time is written as a person writes it", arguments: [
        ("Meet at 04:30.", "Meet at 4:30."), ("From 09:15 to 10:45, then 04:30 PM.", "From 9:15 to 10:45, then 4:30 PM."),
        ("From 16:30 to 04:30.", "From 16:30 to 04:30."), ("It ran 00:30.", "It ran 00:30."), ("2026-01-05 04:30 failed", "2026-01-05 04:30 failed"),
        ("It took 04:30:10.", "It took 04:30:10."), ("Due 04/30.", "Due 04/30."), ("It is 10:04.", "It is 10:04."),
    ])
    func plainTimes(_ said: String, _ expected: String) {
        #expect(TextPipeline.formattedPass(said, vocab: [], smart: true).text == expected)
        #expect(accepts("We meet at 04:30.", "We meet at 4:30."))
        #expect(!accepts("We meet at 04:30.", "We meet at 4:50."))
    }

    @Test("Cleanup is only left out where it surely has nothing to do", arguments: [
        "Send the lamp to Dana, sorry, to Omar.", "Let's meet at the library, actually the bakery.", "I went to the I went to the bakery",
        "Tell Priya to park behind the library. No. Wait. Behind the bakery.", "We should paint it and then we should call Ann and then eat.",
        "Can you meat me at the bakery today?", "Tuesday. No. Wednesday.", "Uh, sure thing.", "Meet at three. No. Four.", "I, I think so.",
        "Like, maybe Tuesday.", "Bring the the cups.", "Four, or rather five.", "Well, you know.", "At three, wait, four.",
    ])
    func rarelySkipped(_ said: String) {
        #expect(TextPipeline.shouldSkipPolish(said, tone: nil) == nil)
        // The app does not decide.
        for app in ["email", "work", "casual", "technical"] {
            #expect(TextPipeline.shouldSkipPolish(said, tone: ToneProfile.original(id: "auto")?.tuned(for: app)) == nil, "\(app)")
        }
    }

    @Test("A very short reply does not wait for a service", arguments: [
        "Yes.", "No.", "Sounds good.", "Sounds good to me.", "I'm sorry.", "Sorry, I can't.", "See you at 4:30.", "No problem.", "Please wait here.", "on my way",
    ])
    func shortReplies(_ said: String) {
        #expect(TextPipeline.shouldSkipPolish(said, tone: nil) != nil)
        for app in ["email", "work", "casual", "technical"] {
            #expect(TextPipeline.shouldSkipPolish(said, tone: ToneProfile.original(id: "auto")?.tuned(for: app)) != nil, "\(app)")
        }
        // Somebody who asks for the cleanup of a saved text gets it.
        #expect(TextPipeline.shouldSkipPolish(said, tone: nil, isAsked: true) == nil)
    }

    @Test("The check takes what the instruction shows")
    func examplesPass() {
        for example in TextPipeline.dictationFewShot {
            let given = TextPipeline.formattedPass(example.user, vocab: [], smart: true, isForService: true)
            #expect(TextPipeline.protectedWritingLiteralsIntact(source: given.text, candidate: example.assistant), "\(example.assistant)")
            let verdict = TextPipeline.evaluatePolish(source: given.text, candidate: example.assistant, structured: given.structured, mayAddLists: false)
            #expect(!verdict.triggered, "\(verdict.reason ?? "") \(example.assistant)")
        }
        #expect(!TextPipeline.dictationSystemPrompt.contains("—") && !TextPipeline.dictationFewShot.contains { $0.assistant.contains("—") })
        for phrase in ["no wait", "sorry", "I mean", "actually", "make that", "scratch that"] {
            #expect(TextPipeline.dictationSystemPrompt.contains("\"\(phrase)\""))
            // Any of them may replace a day. Only the sure ones excuse a lost "not".
            #expect(accepts("Come on Tuesday, \(phrase), come on Wednesday.", "Come on Wednesday."), "\(phrase)")
            #expect(accepts("Do not come on Tuesday, \(phrase), do not come on Wednesday.", "Do not come on Wednesday.") == !["sorry", "I mean", "actually"].contains(phrase), "\(phrase)")
        }
    }

    @Test func aNameThatSoundsAlikeIsCleaned() {
        let names = [VocabEntry(wrong: "", correct: "Kieran")]
        #expect(TextPipeline.shouldSkipPolish("Ask Kieren.", tone: nil, vocab: names) == nil)
        #expect(TextPipeline.shouldSkipPolish("Ask Kieren for the keys.", tone: nil, vocab: names) == nil)
        #expect(TextPipeline.shouldSkipPolish("Ask Kieran for the keys.", tone: nil, vocab: names) == "already_clean")
    }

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
        "She missed her period.", "We were closed during that period.", "Sales fell in this period.", "The house is from the Victorian period.",
        "She missed her period", "The house is from the Victorian period",
        "I know it is late, but never mind that.", "It is raining. Never mind that. Let's go.",
        "There is still a huge question mark.", "That was an odd exclamation point.", "It came to a sudden full stop.",
        "The doctor checked his colon yesterday.", "The doctor checked her colon yesterday.", "My uncle has colon problems.",
        "You need a second comma here.", "They launched a brand new line yesterday.", "Mira showed her new line today.",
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
        ("Send it tomorrow period.", "Send it tomorrow."),
        ("Bring the lamp period new line Call Sam", "Bring the lamp.\nCall Sam"),
        ("Do you have a car question mark", "Do you have a car?"),
        ("Are you at the office question mark.", "Are you at the office?"),
        ("I told her comma then we left", "I told her, then we left"),
        ("Bring eggs comma milk and bread", "Bring eggs, milk and bread"),
    ])
    func commandsWork(_ said: String, _ expected: String) {
        #expect(TextPipeline.formattedPass(said, vocab: [], smart: true).text == expected)
    }

    @Test("Only the meaning says how far \"scratch that\" reaches, so the service gets it", arguments: [
        ("Order two lamps for the office, scratch that, three.", "Order two lamps for the office, scratch that, three."),
        ("Tell Dana the meeting is at four. Scratch that. Five.", "Tell Dana the meeting is at four. Scratch that. Five."),
        ("Pay $3.50 to Sam, scratch that, pay him four dollars", "Pay $3.50 to Sam, scratch that, pay him four dollars"),
        ("Bullet point buy milk. Bullet point buy eggs, scratch that, buy bread.", "- Buy milk\n- Buy bread"),
        ("First, buy milk. Second, buy eggs. Scratch that. Second, buy bread.", "1. Buy milk\n2. Buy bread"),
        ("Shopping list: apples, pears, scratch that, plums and milk.", "Shopping list:\n- Apples\n- Plums\n- Milk"),
        ("Call Sam. Buy eggs. Scratch that.", "Call Sam."),
    ])
    func scratchForTheService(_ said: String, _ expected: String) {
        let given = TextPipeline.formattedPass(said, vocab: [], smart: true, isForService: true)
        #expect(given.text.trimmingCharacters(in: .whitespaces) == expected)
        #expect(TextPipeline.shouldSkipPolish("Lamps, scratch that, chairs.", tone: nil) == nil)
    }

    @Test func scratchedAmountsPass() {
        #expect(accepts("Order two lamps for the office, scratch that, three.", "Order three lamps for the office."))
        #expect(accepts("Tell Dana the meeting is at four. Scratch that. Five.", "Tell Dana the meeting is at five."))
        #expect(accepts("There is still a huge question mark.", "There is still a huge question mark."))
    }

    @Test("Spoken punctuation alone does not turn polish off")
    func inlinePunctuationStillPolishes() {
        #expect(!TextPipeline.formattedPass("um bring eggs comma milk and bread", vocab: [], smart: true).structured)
        #expect(TextPipeline.formattedPass("Bullet point buy milk", vocab: [], smart: true).structured)
    }

    @Test("The speaker's own opening is kept, the model's is removed")
    func openings() {
        #expect(TextPipeline.cleanedDictation("Here's my address: 12 Main St", spoken: "here's my address 12 main st")
                == "Here's my address: 12 Main St")
        #expect(TextPipeline.cleanedDictation("Here is the cleaned text: Call Bob.", spoken: "um call bob") == "Call Bob.")
        #expect(TextPipeline.cleanedDictation("Here's the plan: we meet at six.", spoken: "So here's the plan, we meet at six.")
                == "Here's the plan: we meet at six.")
        #expect(TextPipeline.cleanedDictation("Here is my address: 12 Elm Street.", spoken: "Okay, here's my address: 12 Elm Street")
                == "Here is my address: 12 Elm Street.")
        #expect(TextPipeline.cleanedDictation("Sure, here you go: call Bob.", spoken: "um call bob") == "call Bob.")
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
            #expect(count > 50 || StyleGuard.refusal(source: text, candidate: "eight " + text) != nil, "\(count) times")
        }
    }

    /// Before, the "No." cost the whole cleanup, on the Mac and on the iPhone.
    @Test(arguments: [AudioSourceKind.macDictation, .iPhoneKeyboard])
    func correctionIsPastedClean(source: AudioSourceKind) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pf-speech-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let audio = root.appendingPathComponent("capture.wav")
        try testWAV(seconds: 2, level: 8).write(to: audio)
        let transport = ScriptedTransport { request in
            let isWriting = request.url?.path().hasSuffix("/chat/completions") == true
            let answer: [String: Any] = isWriting
                ? ["choices": [["message": ["content": Self.bakeryClean], "finish_reason": "stop"]]] : ["text": Self.bakery]
            return HTTPResponse(statusCode: 200, data: try JSONSerialization.data(withJSONObject: answer))
        }
        let coordinator = DictationCoordinator(database: try FlowDatabase(rootDirectory: root), vault: KeychainVault(readOnly: CloudConfig(groqKey: "g")), transport: transport)
        let result = try await coordinator.processRecording(audioURL: audio, source: source, durationMS: 2000)
        #expect(result.text == Self.bakeryClean && result.item.polishSkippedReason == nil && !result.item.semanticGuardTriggered)
    }
}
