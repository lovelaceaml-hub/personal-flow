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
         "Lock the door. Somebody should stand there, and I'm not sure. Call Ann."),
        ("um five hundred for the, for the hall", "Five hundred dollars for the hall.", "Five hundred for the hall."),
        ("take 15 mg twice", "Take 50 mg twice.", "Take 15 mg twice."),
        ("take 5 mg tonight", "Take five mg and fifty mg tonight.", "Take 5 mg tonight."),
        ("take 5mg with no food for 2 days", "Take with no food for 2 days.", "Take 5mg with no food for 2 days."),
        ("send 5 to Al and 9 to Bo", "Send 9 to Al and 5 to Bo.", "Send 5 to Al and 9 to Bo."),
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

    @Test("Who thinks, and a house number, stay what they were", arguments: [
        ("don't send it yet, ask me first what I think after you try it", "Don't send it yet. What do you think, after you try it?"),
        ("it writes what I said, what I want is the clean one", "It writes what I said. What you want is the clean one."),
        ("pick it up from the neighbor at number twelve oh five", "Pick it up from the neighbor at number 12:05."),
        ("she is in room four fifteen", "She is in room 4:15."),
        ("I need 30 chairs. No, sorry, I can't come", "I can't come."),
    ])
    func peopleAndLabels(_ said: String, _ written: String) { #expect(refusal(said, written)) }

    @Test("The same number in digits is no doubt", arguments: [
        ("pick it up at number twelve oh five", "Pick it up at number 1205."), ("she is in room two oh six and he is in room two sixty", "She is in room 206 and he is in room 260."),
        ("the recipe says two fifty grams of flour", "The recipe says 250 grams of flour."),
        ("the default should be the last 30 days, no, sorry, the last 90 days", "The default should be the last 90 days."),
        ("you know, I mean, I was thinking you could come", "I was thinking you could come."),
        ("a hundred people came in nineteen eighty four", "100 people came in 1984."), ("we got a hundred and five dollars", "We have $105."),
        ("give me ten fifteen minutes", "Give me 10 to 15 minutes."), ("see you at ten fifteen", "See you at 10:15."), ("in twenty twenty seven", "In 2027."),
        ("please ask everybody for ten dollars each by Friday, or should it be twelve, let's say twelve", "Please ask everybody for twelve dollars each by Friday."), ("it's ten dollars, no, make it twelve", "It's $12."),
        ("we need eggs, two dozen, and flour, and pick up the parcel at number twelve, oh and candles, maybe six", "We need:\n- Eggs, two dozen\n- Flour\n- Candles, maybe six\n\nPick up the parcel at number twelve."),
    ])
    func sameNumber(_ said: String, _ written: String) { #expect(!refusal(said, written)) }

    @Test func aDoubtSaidTwiceMayBeWrittenOnce() {
        #expect(TextPipeline.changedDoubts(source: "It wasn't, the light wasn't on, I don't know, maybe it broke", written: "The light wasn't on. Maybe it broke.").isEmpty)
        #expect(TextPipeline.changedDoubts(source: "We can't, we can't get the van, and maybe, maybe Monday", written: "We can't get the van. Maybe Monday.").isEmpty)
        #expect(TextPipeline.changedDoubts(source: "No, we can go", written: "We can go.").isEmpty)
        #expect(TextPipeline.changedDoubts(source: "no that's fine", written: "No, that's fine.").isEmpty)
        #expect(TextPipeline.changedDoubts(source: "There is no water", written: "There is water.") == ["no"])
        // One of two that say different things.
        #expect(TextPipeline.changedDoubts(source: "Do not lock the gate. Ann does not have a key.", written: "Lock the gate. Ann does not have a key.") == ["not"])
        // A correction takes back what is close to it.
        #expect(TextPipeline.changedDoubts(source: "We can't go. No. Wait. We can go.", written: "We can go.").isEmpty)
        #expect(TextPipeline.changedDoubts(source: "Do not lock the gate. Feed the cat. Call Ann. Park here. No. Wait. Park there.", written: "Lock the gate. Feed the cat. Call Ann. Park there.") == ["not"])
    }

    @Test func nothingIsPutBackAcrossLinesOrInAnAddress() {
        #expect(TextPipeline.keepingSpokenParts(source: "order 1 red cable and 2 blue cables", written: "1. Order red cable\n2. Order blue cables").map { refusal("order 1 red cable and 2 blue cables", $0) } != false)
        #expect(TextPipeline.keepingSpokenParts(source: "visit https://example.com/5grams", written: "Visit https://example.com/5g.").map { refusal("visit https://example.com/5grams", $0) } != false)
    }

    /// Before, one number cost the whole cleanup, on the Mac and on the iPhone.
    @Test(arguments: [AudioSourceKind.macDictation, .iPhoneKeyboard])
    func aDictationKeepsItsCleanup(source: AudioSourceKind) async throws {
        try await withRoot { root in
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

    @Test func onlyAShortFinishedSentenceIsPastedWithoutCleanup() {
        #expect(TextPipeline.shouldSkipPolish("The boxes come at four on Friday.", tone: nil) == "already_clean")
        for text in ["So the boxes come at four.", "I told him, I told him it is late.", "We went home and then we ate.",
                     "The boxes come at four and we need somebody at the gate to let the driver in."] {
            #expect(TextPipeline.shouldSkipPolish(text, tone: nil) == nil, "\(text)")
        }
    }
}
