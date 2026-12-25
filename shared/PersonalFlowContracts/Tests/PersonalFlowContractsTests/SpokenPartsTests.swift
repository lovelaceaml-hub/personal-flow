import Foundation
@testable import PersonalFlowContracts
import Testing

/// One doubtful number or "not" goes back to what was said, and the rest of the cleanup stays.
@Suite struct SpokenPartsTests {
    private func refusal(_ said: String, _ written: String) -> Bool {
        TextPipeline.evaluateSemanticInvariant(rawDeterministic: said, polishedCandidate: written).triggered
            || !TextPipeline.changedDoubts(source: said, written: written).isEmpty || TextPipeline.swapsPeople(source: said, written: written)
    }

    @Test(arguments: [
        ("So the total for the roof is going to be about twelve four hundred and then they want half of that up front",
         "The total for the roof is going to be about 12,400, and they want half of that up front.",
         "The total for the roof is going to be about twelve four hundred, and they want half of that up front."),
        ("it was in nineteen eighty four I think, and we paid one fifty for it", "It was in 1984, I think, and we paid $150 for it.",
         "It was in 1984, I think, and we paid one fifty for it."),
        // What the speaker took back never returns alone.
        ("close at four, and um ask everybody for ten dollars each by Friday, or or should it be twelve, let's say twelve, and bring cups",
         "Close at four. Ask everybody for fifteen dollars each by Friday. Bring cups.",
         "Close at four. Ask everybody for ten dollars each by Friday, or should it be twelve, let's say twelve. Bring cups."),
        ("Lock the door. And then somebody should stand there, and I'm not, I'm not sure, but call Ann", "Lock the door. Somebody should stand there. Call Ann.",
         "Lock the door. Then somebody should stand there, and I'm not sure. Call Ann."),
        ("um five hundred for the, for the hall", "Five hundred dollars for the hall.", "Five hundred for the hall."),
        ("take 15 mg twice", "Take 50 mg twice.", "Take 15 mg twice."),
        ("take 5 mg tonight", "Take five mg and fifty mg tonight.", "Take 5 mg tonight."),
        ("take 5mg with no food for 2 days", "Take with no food for 2 days.", "Take 5mg with no food for 2 days."),
        ("send 5 to Al and 9 to Bo", "Send 9 to Al and 5 to Bo.", "Send 5 to Al and 9 to Bo."),
        ("so um I need you to change the export and it's slow", "I need to change the export. It's slow.", "I need you to change the export. It's slow."),
        ("do not send it to the client", "Send it to the client.", "Do not send it to the client."),
        ("maybe we should go", "We should go.", "Maybe we should go."),
        ("he said he's done", "He said he's not done.", "He said he's done."),
    ])
    func onlyTheDoubtfulPartIsPutBack(_ said: String, _ written: String, _ expected: String) {
        #expect(refusal(said, written))
        #expect(TextPipeline.keepingSpokenParts(source: said, written: written) == expected)
        #expect(!refusal(said, expected))
    }

    @Test("What goes back is a whole sentence, without the stutter and without the ends of its neighbours", arguments: [
        ("What I want is, first, a date filter for the last 30 days. Second, the, the file name should have the date in it. And third, um, leave the the column order alone, don't change it, you know, ever.",
         "What I want is:\n1. A date filter for the last 90 days.\n2. The file name should have the date in it.\n3. Leave the column order alone.",
         "What I want is:\n1. A date filter for the last 30 days.\n2. The file name should have the date in it.\n3. Leave the column order alone, don't change it ever."),
        ("so the the recipe is fine but I think um I think Ingrid never used never used the big one, that one is new", "The recipe is fine but I think Ingrid used the big one. That one is new.",
         "The recipe is fine but I think Ingrid never used the big one. That one is new."),
    ])
    func wholeSentences(_ said: String, _ written: String, _ kept: String) {
        #expect(TextPipeline.keepingSpokenParts(source: said, written: written) == kept, "\(TextPipeline.keepingSpokenParts(source: said, written: written) ?? "nil")")
    }

    @Test("The sentence that goes back is the whole one, and its neighbors stay whole", arguments: [
        ("Ask the office. Maybe they know.", "Ask the office if they know.", "Ask the office. Maybe they know."),
        ("That works fine. No, you can keep the ladder.", "That works fine. You can keep the ladder.", "That works fine. No, you can keep the ladder."),
        ("Up to you. Do not call them.", "Up to you, call them.", "Up to you. Do not call them."),
        ("The paint is still wet on the door. Do not touch the handle.", "The paint is still wet on the door. Touch the handle.", "The paint is still wet on the door. Do not touch the handle."),
        ("The paint is still wet on the door. Do not touch the handle.", "The paint is still wet on the doors. Touch the handle.", "The paint is still wet on the door. Do not touch the handle."),
        ("the paint is still wet on the door do not touch the handle", "The paint is still wet on the door. Touch the handle.", "The paint is still wet on the door do not touch the handle."),
        ("We leave on Friday maybe. Call Rosa about the keys.", "We leave on Friday. Call Rosa about the keys.", "We leave on Friday maybe. Call Rosa about the keys."),
        // The words at its ends belong to it.
        ("I don't think so. Lena has the keys.", "I think so. Lena has the keys.", "I don't think so. Lena has the keys."),
        ("He's not okay. Call the doctor please.", "He's okay. Call the doctor please.", "He's not okay. Call the doctor please."),
        ("I won't be home by then.", "I will be home by then.", "I won't be home by then."),
        ("Because of the rain we can't use the yard.", "Because of the rain we can use the yard.", "Because of the rain we can't use the yard."),
        ("So far we haven't sold any lamps.", "So far we have sold any lamps.", "So far we haven't sold any lamps."),
        ("So far we have 15 lamps. Lena has 3.", "We have 50 lamps. Lena has 3.", "So far we have 15 lamps. Lena has 3."),
        ("Because of the rain, we can't paint today. Maybe Friday.", "We can paint today. Maybe Friday.", "Because of the rain, we can't paint today. Maybe Friday."),
        ("Lena is coming. So is Omar. We don't have enough food.", "Lena is coming. We have enough food.", "Lena is coming. So is Omar. We don't have enough food."),
        ("Or we don't go at all. It's up to you.", "We go. It's up to you.", "Or we don't go at all. It's up to you."),
        ("So we didn't go. Lena was tired.", "We did go. Lena was tired.", "We didn't go. Lena was tired."),
        ("I saw Omar, Omar didn't see me.", "I saw Omar, Omar did see me.", "I saw Omar, Omar didn't see me."),
        // A number beside it is said once.
        ("the rent is 900 dollars but we can't pay it yet", "The rent is $900. We can pay it yet.", "The rent is 900 dollars but we can't pay it yet."),
        ("It costs 40 dollars, sorry, 50 dollars. We can't pay that.", "It costs $50. We can pay that.", "It costs $50. We can't pay that."),
        ("Our kids are three and five. They don't eat fish.", "Our kids are 3 and 5. They eat fish.", "Our kids are 3 and 5. They don't eat fish."),
        ("why didn't you call me I was home all day", "Why did you call me? I was home all day.", "Why didn't you call me? I was home all day."),
        ("ask me first what I think after you try it", "Ask me first. What do you think? After you try it.", "Ask me first. What I think. After you try it."),
        // Its own first words also stand in the next one.
        ("I know. It costs 15 dollars. I know Omar can pay.", "I know it costs $50. I know Omar can pay.", "I know. It costs 15 dollars. I know Omar can pay."),
        // What cleanup left out at the end of the sentence before would stand alone, so that one goes back too.
        ("We need the big table for the party or something like that I guess. Bring 15 chairs.", "We need the big table for the party. Bring 50 chairs.",
         "We need the big table for the party or something like that I guess. Bring 15 chairs."),
        ("We have to go now. We can't wait for him.", "We have to go. We can wait for him.", "We have to go now. We can't wait for him."),
        ("He's 6 and a half. He can't read yet.", "He's 6. He can read yet.", "He's 6 and a half. He can't read yet."),
        ("Don't talk to him. It costs 15 dollars.", "Don't talk. It costs $50 to him.", "Don't talk to him. It costs 15 dollars."),
        ("I can't, and you can't either. It costs 15 dollars.", "I can't. It costs $50.", "I can't, and you can't either. It costs 15 dollars."),
        // A whole sentence comes back.
        ("You're not late. You're early. Sit down.", "You're late. Sit down.", "You're not late. You're early. Sit down."),
        ("We need the chairs tomorrow night. Take 15 of them.", "We need the chairs tomorrow. Bring 50 of them.", "We need the chairs tomorrow night. Take 15 of them."),
        // One end is enough, and a question stays one.
        (#"He said "bring 15 chairs." Then he left."#, #"He said "Bring 50 chairs." Then he left."#, #"He said "bring 15 chairs." Then he left."#),
        (#"he said "we need 15 chairs""#, #"He said "We need 50 chairs.""#, #"He said "we need 15 chairs.""#),
        ("we need more chairs (about 15)", "We need more chairs (about 50).", "We need more chairs (about 15)."),
        ("can't you bring the chairs", "Can you bring the chairs?", "Can't you bring the chairs?"),
        ("won't you need the chairs", "Will you need the chairs?", "Won't you need the chairs?"),
        ("can't come today", "Can you come today?", "Can't come today."),
        ("it's not raining is it", "It's raining, is it?", "It's not raining is it?"),
        // The unit goes back with its number, and so does what was left out behind it.
        ("Dinner is 30 dollars, the bus is 5 dollars.", "Dinner is 30 euros, the bus is 5 euros.", "Dinner is 30 dollars, the bus is 5 dollars."),
        ("The ticket is 30 euros for each of us.", "The ticket is 30 dollars for each of us.", "The ticket is 30 euros for each of us."),
        ("It is 30 dollars, I mean euros.", "It is 30 euros.", "It is 30 dollars, I mean euros."),
        ("It is 30 dollars or euros.", "It is 30 euros.", "It is 30 dollars or euros."),
        ("It's thirty dollars. I mean euros. Call Lena.", "It's 30 euros. Call Lena.", "It's thirty dollars. I mean euros. Call Lena."),
        ("it's five below outside", "It's -5 outside.", "It's five below outside."),
        ("the budget is fifty for flowers uh sixty for food and like seventy for the hall", "Budget:\n- $50 for flowers\n- $60 for food\n- $70 for the hall",
         "Budget:\n- Fifty for flowers\n- Sixty for food\n- Seventy for the hall"),
        // With another word changed beside it, the whole sentence goes back.
        ("the hall costs 30 dollars a month", "The hall costs 30 euros a year.", "The hall costs 30 dollars a month."),
        ("take it before five", "Take it after 5 pm.", "Take it before five."),
        ("send 50 euros to Lena", "Get $50 from Lena.", "Send 50 euros to Lena."),
        // A sentence behind it is not lost, and nothing is torn that begins like the next one.
        ("The hall costs fifty. I mean euros.", "The hall is $50.", "The hall costs fifty. I mean euros."),
        ("the hall costs thirty for Lena. Lena will bring the chairs", "The hall costs $30. Lena will bring the chairs.", "The hall costs thirty for Lena. Lena will bring the chairs."),
        ("the ticket costs 30 euros. Euros are fine.", "The ticket is $30. Euros are fine.", "The ticket costs 30 euros. Euros are fine."),
        // Moved, so it may not stand there twice.
        ("it costs thirty if you want we can go", "It costs $30. We can go if you want.", "It costs thirty. We can go if you want."),
        ("drinks 40 euros and music fifty", "Drinks: $40\nMusic: $50", "Drinks: 40 euros\nMusic: fifty"),
        ("I owe Ann one fifty a month, and the hall costs forty five", "- Ann: $150\n- Hall: $45", "- Ann: one fifty a month\n- Hall: forty five"),
        ("is that like 15 dollars", "Is it $50?", "Is that like 15 dollars?"),
        // Its words stand in a longer sentence too, and it says something else.
        ("The hall is free. Bring 15 chairs. The hall is free if Lena pays.", "Bring 50 chairs. The hall is free if Lena pays.",
         "The hall is free. Bring 15 chairs. The hall is free if Lena pays."),
    ])
    func neighbors(_ said: String, _ written: String, _ kept: String) {
        #expect(refusal(said, written))
        #expect(TextPipeline.keepingSpokenParts(source: said, written: written) == kept, "\(TextPipeline.keepingSpokenParts(source: said, written: written) ?? "nil")")
    }

    @Test("What cannot go back cleanly refuses the cleanup", arguments: [
        // The sentence was moved, and would stand there twice.
        ("Call Lena. She doesn't know yet. The party starts at 7. Bring 2 cakes.", "The party starts at 7. Bring 2 cakes. Call Lena. She knows."),
        ("Bring the towels. Oh, and bug spray, not the green one, I always forget the bug spray.", "- Towels\n- Bug spray\n\nBring the green one."),
        ("Lena can go on Friday. You can't. We need 2 cars.", "You and Lena can go on Friday. We need 2 cars."),
        // Two items of a list would become one.
        ("Don't buy milk, don't buy eggs, and maybe get bread.", "- Buy milk\n- Buy eggs\n- Get bread"),
    ])
    func refusesWhatWouldBeTorn(_ said: String, _ written: String) {
        #expect(refusal(said, written) && TextPipeline.keepingSpokenParts(source: said, written: written) == nil, "\(TextPipeline.keepingSpokenParts(source: said, written: written) ?? "nil")")
    }

    @Test("Around one mistake nothing is lost, doubled or torn, wherever it stands", arguments: [
        ("Do not touch the handle.", "Touch the handle."), ("Maybe call Rosa first.", "Call Rosa first."), ("We need 12 chairs for the hall.", "We need 10 chairs for the hall."),
        ("Only Omar has the key.", "Omar has the key."), ("The meeting is on Tuesday morning.", "The meeting is on Thursday morning."), ("No, you can keep the ladder.", "You can keep the ladder."),
    ])
    func everySentenceStands(_ said: String, _ wrote: String) {
        func sentences(_ text: String) -> [String] {
            text.replacing(#/\s+/#, with: " ").replacing(#/([.!?]) /#) { "\($0.output.1)\n" }.split(separator: "\n").map { $0.lowercased() }
        }
        func words(_ text: String) -> [String: Int] {
            Dictionary(SpokenCorrection.words(text).filter { SpokenCorrection.saysSomething($0) || $0.contains(where: \.isNumber) }.map { ($0, 1) }, uniquingKeysWith: +)
        }
        let around = ["", "Ask the office.", "Fine by me.", "Yes.", "The paint is still wet on the door."]
        var repaired = 0, all = 0
        for before in around { for after in around where before != after || before.isEmpty {
            let source = [before, said, after].filter { !$0.isEmpty }.joined(separator: " ")
            var candidates = [[before, wrote, after].filter { !$0.isEmpty }.joined(separator: " "), [before, wrote, after].filter { !$0.isEmpty }.joined(separator: "\n\n")]
            if !before.isEmpty {
                candidates.append((before.dropLast() + ", " + wrote.prefix(1).lowercased() + wrote.dropFirst() + " " + after).trimmingCharacters(in: .whitespaces))
                candidates.append((wrote + " " + after).trimmingCharacters(in: .whitespaces))
                candidates.append([after, wrote, before].filter { !$0.isEmpty }.joined(separator: " "))
            }
            for written in candidates {
                all += 1
                guard let kept = TextPipeline.keepingSpokenParts(source: source, written: written), !refusal(source, kept) else { continue }
                repaired += 1
                let spoken = words(source), given = words(written), now = words(kept), whole = Set(sentences(source) + sentences(written))
                #expect(spoken.allSatisfy { now[$0.key] != nil || given[$0.key] == nil && !words(said).keys.contains($0.key) }, "lost: \(source) | \(written) | \(kept)")
                #expect(now.allSatisfy { $0.value <= max(spoken[$0.key, default: 0], given[$0.key, default: 0]) }, "doubled: \(source) | \(written) | \(kept)")
                #expect(sentences(kept).allSatisfy(whole.contains), "torn: \(source) | \(written) | \(kept)")
            }
        } }
        #expect(repaired * 10 >= all * 8, "\(repaired) of \(all)")
    }

    @Test("Who thinks, and a house number, stay what they were", arguments: [
        ("don't send it yet, ask me first what I think after you try it", "Don't send it yet. What do you think, after you try it?"),
        ("it writes what I said, what I want is the clean one", "It writes what I said. What you want is the clean one."),
        ("pick it up from the neighbor at number twelve oh five", "Pick it up from the neighbor at number 12:05."),
        ("she is in room four fifteen", "She is in room 4:15."),
        ("I need 30 chairs. No, sorry, I can't come", "I can't come."),
        ("can you bring the ladder tomorrow", "I can bring the ladder tomorrow."), ("will you be home at 6", "I will be home at 6."),
    ])
    func peopleAndLabels(_ said: String, _ written: String) { #expect(refusal(said, written)) }

    @Test("The same number in digits is no doubt", arguments: [
        ("pick it up at number twelve oh five", "Pick it up at number 1205."), ("she is in room two oh six and he is in room two sixty", "She is in room 206 and he is in room 260."),
        ("the recipe says two fifty grams of flour", "The recipe says 250 grams of flour."),
        ("you know, I mean, I was thinking you could come", "I was thinking you could come."),
        ("a hundred people came in nineteen eighty four", "100 people came in 1984."), ("we got a hundred and five dollars", "We have $105."),
        ("give me ten fifteen minutes", "Give me 10 to 15 minutes."), ("see you at ten fifteen", "See you at 10:15."), ("in twenty twenty seven", "In 2027."),
        ("please ask everybody for ten dollars each by Friday, or should it be twelve, let's say twelve", "Please ask everybody for twelve dollars each by Friday."),
        ("we need eggs, two dozen, and flour, and pick up the parcel at number twelve, oh and candles, maybe six", "We need:\n- Eggs, two dozen\n- Flour\n- Candles, maybe six\n\nPick up the parcel at number twelve."),
    ])
    func sameNumber(_ said: String, _ written: String) { #expect(!refusal(said, written)) }

    @Test func aDoubtSaidTwiceMayBeWrittenOnce() {
        #expect(TextPipeline.changedDoubts(source: "The light wasn't on, I don't know, maybe it broke", written: "The light wasn't on. Maybe it broke.").isEmpty)
        // It may break off and start again, or say two things. In doubt it stays as spoken.
        #expect(TextPipeline.changedDoubts(source: "It wasn't, the light wasn't on", written: "The light wasn't on.") == ["not"])
        #expect(TextPipeline.changedDoubts(source: "We can't, we can't get the van, and maybe, maybe Monday", written: "We can't get the van. Maybe Monday.").isEmpty)
        // An answer, which the rest of the sentence does not give.
        #expect(TextPipeline.changedDoubts(source: "No, we can go", written: "We can go.") == ["no"])
        #expect(TextPipeline.changedDoubts(source: "no that's fine", written: "No, that's fine.").isEmpty)
        #expect(TextPipeline.changedDoubts(source: "There is no water", written: "There is water.") == ["no"])
        // One of two that say different things.
        #expect(TextPipeline.changedDoubts(source: "Do not lock the gate. Ann does not have a key.", written: "Lock the gate. Ann does not have a key.") == ["not"])
        // "Actually no" takes back its own "no" and no other one.
        #expect(TextPipeline.changedDoubts(source: "There's no class on Monday, actually no, on Tuesday.", written: "There's class on Tuesday.") == ["no"])
        #expect(TextPipeline.changedDoubts(source: "We have no milk. We leave at 6, wait, no, at 7.", written: "We have milk. We leave at 7.") == ["no"])
        #expect(TextPipeline.changedDoubts(source: "We leave at 6, actually no, at 7. Lena said no.", written: "We leave at 7. Lena said no.").isEmpty)
        // With the comma it may be one thing or two, so a right cleanup is refused here too.
        #expect(TextPipeline.changedDoubts(source: "I can't, and Omar can't either, um, so ask Lena.", written: "I can't and Omar can't either, so ask Lena.") == ["not"])
        #expect(TextPipeline.changedDoubts(source: "I can't, and I just can't. Omar can drive you home.", written: "I just can't and Omar can't drive you home.") == ["not"])
        #expect(TextPipeline.changedDoubts(source: "Omar can't, Lena can't and Ruben can.", written: "Omar can, Lena can't and Ruben can't.") == ["not"])
        #expect(TextPipeline.changedDoubts(source: "I can't, and Omar can't come.", written: "I can't and Omar can come.") == ["not"])
        // One "can't" that goes makes no room for another.
        #expect(TextPipeline.changedDoubts(source: "I can't, and I can't come. Omar can.", written: "I can't come. Omar can't.") == ["not"])
        #expect(TextPipeline.changedDoubts(source: "No, but no dogs please. Cats are fine.", written: "No dogs please. No cats are fine.") == ["no"])
        #expect(TextPipeline.changedDoubts(source: "Never mind, call Lena.", written: "Never call Lena.") == ["never"])
        // A comma alone makes no stutter either, and a real one still goes.
        #expect(TextPipeline.changedDoubts(source: "I can't, Omar can.", written: "I can't, Omar can't.") == ["not"])
        #expect(TextPipeline.changedDoubts(source: "I can't, Omar can't.", written: "I can, Omar can't.") == ["not"])
        #expect(TextPipeline.changedDoubts(source: "No, we have no milk.", written: "No, we have milk.") == ["no"])
        #expect(TextPipeline.changedDoubts(source: "We can't, um, we can't go.", written: "We can't go.").isEmpty)
        #expect(TextPipeline.changedDoubts(source: "The kids can't, can't. Two can.", written: "The kids can't. Two can't.") == ["not"])
        // A stutter makes no room for another one.
        #expect(TextPipeline.changedDoubts(source: "We can't, we can't get the van, but Omar can drive us.", written: "We can't get the van, but Omar can't drive us.") == ["not"])
        #expect(TextPipeline.changedDoubts(source: "There's, you know, room for two more people.", written: "There's no room for two more people.") == ["no"])
        // A correction takes back what is close to it.
        #expect(TextPipeline.changedDoubts(source: "We can't go. No. Wait. We can go.", written: "We can go.").isEmpty)
        #expect(TextPipeline.changedDoubts(source: "Do not lock the gate. Feed the cat. Call Ann. Park here. No. Wait. Park there.", written: "Lock the gate. Feed the cat. Call Ann. Park there.") == ["not"])
    }

    @Test("Names, days, who may, counted things, whole stretches and the question stay", arguments: [
        ("Tell Priya the meeting is on Tuesday.", "Tell Maria the meeting is on Tuesday."),
        ("Tell Priya the meeting is on Tuesday.", "Tell Priya the meeting is on Thursday."),
        ("We meet at the hall on Friday and eat there.", "We meet at the hall and eat there."),
        ("Nobody may use the side door.", "Anybody may use the side door."),
        ("Only call Dana if the van is late.", "Call Dana if the van is late."),
        ("You can park anywhere except the yard.", "You can park anywhere, also in the yard."),
        ("Please bring three chairs and two tables.", "Please bring chairs and tables."),
        ("Lena has the red keys and the blue folder and the spare badge and she will bring the cake too.", "Lena has the red keys and the blue folder."),
        ("What time does the library open on Sunday?", "The library opens at noon on Sunday."),
        ("Did you lock the back door?", "I locked the back door."),
        // "Money", "Tom" and "wedding" begin like days.
        ("Pay the money back on Monday.", "Pay the money back."), ("Ask Tom tomorrow about the keys.", "Ask Tom about the keys."), ("The wedding is on Wednesday at the hall.", "The wedding is at the hall."),
        ("We need six chairs on Friday, no wait, on Monday.", "We need chairs on Monday."),
    ])
    func meaningStays(_ said: String, _ written: String) {
        #expect(!TextPipeline.changedMeaning(source: said, written: written).isEmpty)
        #expect(TextPipeline.keepingSpokenParts(source: said, written: written).map { TextPipeline.changedMeaning(source: said, written: $0).isEmpty } == true, "\(TextPipeline.keepingSpokenParts(source: said, written: written) ?? "nil")")
    }

    @Test("Good cleanup is not taken for a change of meaning", arguments: [
        ("Meet me on Tuesday, no wait, Wednesday.", "Meet me on Wednesday."), ("Meet me on Tuesday. Wait, no, Wednesday.", "Meet me on Wednesday."),
        ("Send it to Omar, no, sorry, to Lena.", "Send it to Lena."), ("we meet on wensday at the hall", "We meet on Wednesday at the hall."),
        ("ask Kara about the keys", "Ask Cara about the keys."), ("I told Jon, I told Jon it is late", "I told Jon it is late."),
        ("nobody picked up, nobody called me back", "Nobody picked up or called me back."), ("no one was there", "Nobody was there."),
        ("I only, I only need the small one", "I only need the small one."), ("we need two things, the van and the key", "We need the van and the key."),
        ("order two lamps, scratch that, three lamps", "Order three lamps."), ("it takes ten, no, twelve minutes", "It takes twelve minutes."),
        ("half past four works and we are twelve people", "4:30 works, and we are 12 people."), ("the default is the last thirty days, no, sorry, the last ninety days", "The default is the last 90 days."),
        ("um so what time does the library open on Sunday?", "What time does the library open on Sunday?"), ("it is late, you know what I mean? so let us go", "It is late, so let us go."),
        ("can you, can you bring the ladder?", "Can you bring the ladder?"), ("I was going to say something about the, well anyway, the boxes come at four", "The boxes come at four."),
    ])
    func goodCleanupPasses(_ said: String, _ written: String) {
        #expect(TextPipeline.changedMeaning(source: said, written: written).isEmpty, "\(TextPipeline.changedMeaning(source: said, written: written))")
    }

    @Test("A dictionary name may be spelled right, however it was heard", arguments: [
        ("ChatGPT", "ask chat gpt about the van", "Ask ChatGPT about the van."), ("GitHub", "push it to git hub now", "Push it to GitHub now."),
        ("Eli", "ask ely about the keys", "Ask Eli about the keys."), ("Cara", "ask kara about the keys", "Ask Cara about the keys."),
        ("CO-OP", "meet at the co op", "Meet at the CO-OP."),
    ])
    func dictionaryNames(_ name: String, _ said: String, _ written: String) {
        #expect(TextPipeline.insertedVocabularyTerms([VocabEntry(wrong: "", correct: name)], raw: said, output: written).isEmpty)
        #expect(TextPipeline.insertedVocabularyTerms([VocabEntry(wrong: "", correct: name)], raw: "feed the cat", output: "Feed the cat, \(name).") == [name])
    }

    @Test func aNameHeardAsTwoWordsIsOffered() {
        #expect(TextPipeline.relevantVocabularyHint([VocabEntry(wrong: "", correct: "ChatGPT"), VocabEntry(wrong: "", correct: "Wexcombridge")], in: "ask chat gpt about it") == "ChatGPT")
    }

    @Test("Code, files, links and quotes that were said in words", arguments: [
        ("uh run git status and check the build Cache function", "Run git status and check the buildCache function."),
        ("Open the file config dot json.", "Open the file config.json."), ("run it with dash dash verbose", "Run it with --verbose."),
        ("my I phone is broken", "My iPhone is broken."), ("write to ann at example dot com", "Write to ann@example.com."),
        ("He said yes I'm coming and left.", "He said, \"Yes, I'm coming,\" and left."), ("example.com is down", "Example.com is down."),
        ("the U.S. team", "The US team."), ("This works.Then it stops.", "This works. Then it stops."),
        ("Write to ann@example.com, no wait, joe@example.com.", "Write to joe@example.com."), ("run it with --dry-run, no wait, with --force", "Run it with --force."),
        ("There maybe a problem with the oven.", "There may be a problem with the oven."),
        ("the party is on May 5, sorry, May 6", "The party is on May 6."),
    ])
    func saidInWords(_ said: String, _ written: String) { #expect(!refusal(said, written) && TextPipeline.literalsIntact(source: said, candidate: written)) }

    @Test("Code, files and links that nobody said", arguments: [
        ("open the config file", "Open config.json."), ("run it", "Run it with --force."), ("write to ann", "Write to ann@example.com."),
        ("write to ann@example.com and joe@example.com", "Write to joe@example.com."), ("check buildCache", "Check buildcache."),
        ("Write to ann@example.com, no wait, call her.", "Write to joe@example.com."), ("there may be a problem", "There is a problem."),
        ("we went to the kids", "We went to the two kids."),
        // "To", "for" and "ate" are words far more often than misheard numbers.
        ("We waited for hours for the bus.", "We waited 4 hours for the bus."), ("I need to buy lamps for the hall.", "I need 2 lamps for the hall."), ("we have to kids", "We have two kids."),
    ])
    func neverSaid(_ said: String, _ written: String) { #expect(refusal(said, written) || !TextPipeline.literalsIntact(source: said, candidate: written)) }

    @Test func aDictionaryNameMayReplaceWhatWasHeard() {
        let names = [VocabEntry(wrong: "on sang hong", correct: "Ansanhong")]
        #expect(TextPipeline.changedMeaning(source: "we spoke with on sang hong today", written: "We spoke with Ansanhong today.", vocab: names).isEmpty)
    }

    @Test func nothingIsPutBackAcrossLinesOrInAnAddress() {
        #expect(TextPipeline.keepingSpokenParts(source: "order 1 red cable and 2 blue cables", written: "1. Order red cable\n2. Order blue cables").map { refusal("order 1 red cable and 2 blue cables", $0) } != false)
        #expect(TextPipeline.keepingSpokenParts(source: "visit https://example.com/5grams", written: "Visit https://example.com/5g.").map { refusal("visit https://example.com/5grams", $0) } != false)
    }

    /// Before, one number cost the whole cleanup, on the Mac and on the iPhone.
    @Test(arguments: [AudioSourceKind.macDictation, .iPhoneKeyboard])
    func aDictationKeepsItsCleanup(source: AudioSourceKind) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pf-parts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let db = try FlowDatabase(rootDirectory: root)
        let audio = root.appendingPathComponent("capture.wav")
        try testWAV(seconds: 2).write(to: audio)
        let said = "so um the roof is going to be twelve four hundred and I told him, I told him we can't do that before May"
        let transport = ScriptedTransport { request in
            let isWriting = request.url?.path().hasSuffix("/chat/completions") == true
            let answer: [String: Any] = isWriting
                ? ["choices": [["message": ["content": "The roof is going to be 12,400. I told him we can't do that before May."], "finish_reason": "stop"]]]
                : ["text": said]
            return HTTPResponse(statusCode: 200, data: try JSONSerialization.data(withJSONObject: answer))
        }
        let vault = KeychainVault(readOnly: CloudConfig(groqKey: "g"))
        let result = try await DictationCoordinator(database: db, vault: vault, transport: transport)
            .processRecording(audioURL: audio, source: source, durationMS: 2000)
        #expect(result.text == "The roof is going to be twelve four hundred. I told him we can't do that before May.")
        #expect(result.polished && result.item.polishSkippedReason == nil && result.item.deliveredText == result.text)
    }
}
