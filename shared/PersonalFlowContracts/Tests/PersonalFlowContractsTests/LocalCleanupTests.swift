import Testing
@testable import PersonalFlowContracts

@Suite("Clean up on the device")
struct LocalCleanupTests {
    @Test("Spacing, punctuation, repeats and capitals")
    func tidies() {
        #expect(LocalCleanup.clean("hello  team,we meet at 7:30 PM.please bring the the notes and i will too")
            == "Hello team, we meet at 7:30 PM. Please bring the notes and I will too")
        #expect(LocalCleanup.clean("Already clean.") == "Already clean.")
        #expect(LocalCleanup.clean("bring chairs\nbring tables. then call me") == "Bring chairs\nBring tables. Then call me")
        #expect(LocalCleanup.clean("i think i'm late and i know it") == "I think I'm late and I know it")
    }

    @Test("A finished text gets the period it lacks, part of a text does not")
    func period() {
        let text = "hello team, the hall opens at 9 on Friday"
        #expect(LocalCleanup.clean(text) == "Hello team, the hall opens at 9 on Friday")
        #expect(LocalCleanup.clean(text, endsText: true) == "Hello team, the hall opens at 9 on Friday.")
        #expect(LocalCleanup.clean(text + " ", endsText: true) == "Hello team, the hall opens at 9 on Friday. ")
        #expect(LocalCleanup.clean("Is it open? The keys are in the hall", endsText: true) == "Is it open? The keys are in the hall.")
        #expect(LocalCleanup.clean("The keys are here.\n\nThe hall opens at nine on Friday", endsText: true) == "The keys are here.\n\nThe hall opens at nine on Friday.")
    }

    @Test("No period where it may be wrong", arguments: [
        "See you there", "What time does the hall open", "Hello Sam, can you bring the keys", "We need chairs. Do you have some left",
        "The hall opens at nine, doesn't it", "Shopping for the party on Friday:\n- Two bags of apples and pears", "1. Call the hall about the keys",
        "Thank you for all of the help\nSam and the whole team", "The page is at https://example.com/a", "The hall opens at nine on Friday 🙂",
        "Hello Sam, what time does the hall open", "Sam, is the hall open on Friday", "Good morning, are the keys still in the hall",
        "Any idea about the hall on Friday", "Hello Sam does the hall open on Friday", "Hello Sam is the hall open on Friday", "Good morning are the keys still in the hall",
        "The wifi password is blue42chairs", "The code for the door is 482", "The wifi password is sunflower", "We meet in room 4821", "The page is at trenitalia.it",
        "Thank you for the help.\n\nSam and the whole team", "Please bring the chairs to the",
        "The hall opens at nine on Friday!", "Morgen bringen wir die blauen Hefte und die Schlüssel mit",
    ])
    func noPeriod(_ text: String) { #expect(LocalCleanup.clean(text, endsText: true) == text) }

    @Test("Links, addresses and quotes stay exactly as they are, and are never spell checked")
    func literals() {
        var asked = [String]()
        let result = LocalCleanup.clean("see  https://example.com/a,b and \"teh  sign\" plz") { word, _, _ in
            asked.append(word)
            return word == "plz" ? "please" : nil
        }
        #expect(result == "See https://example.com/a,b and \"teh  sign\" please")
        #expect(!asked.contains("teh") && !asked.contains("example"))
    }

    @Test("Addresses without https, initials, decimals and line breaks stay as they are", arguments: [
        "Tickets at trenitalia.it before 5", "See x.com/i/status/42 today", "Open example.com/a,b now", "Go to shop.example.com/i?x=a,b now",
        "The A.I. is on", "It ends at 5 p.m. on Friday", "About 3.5 km 🙂 or so", "One line\n\nAnother line",
        "Watch youtu.be/abc?t=5,9 tonight", "Trains are on trenitalia.it/a,b now", "iPhone and iPad are both charged", "eBay has it. iPhone too",
        "Bring snacks, i.e., nuts and fruit", "We fly to Hawai'i in May", "Chairs, tables, etc. are in the hall", "It is the blue team vs. the red team",
        "What it is is a good plan", "Please log in in the morning", "I will come with it it's no trouble", "Choose (i) the hall or (ii) the garden",
        "Ho visto i ragazzi e i loro amici davanti alla scuola", "Kupiłem chleb i mleko, a potem wróciłem do domu",
        "Nous arrivons demain matin avec les enfants ! Est-ce que la salle est ouverte ?",
        "The hall opens at nine on Friday morning and the blue chairs are\nalready standing there for all of the people who come in early on\nthat day.",
        "Without it it will not start", "This is the hall we went to to get chairs", "I told you you could come along", "Take one vitamin A a day", "I would say... well, it depends",
        "The chairs are already standing in the hall on the left,\nand the tables are there too",
        "i. Chairs for the hall\nii. Tables for the garden",
    ])
    func leavesAlone(_ text: String) { #expect(LocalCleanup.clean(text) == text) }

    @Test("Words in another language are not corrected, English with mistakes is")
    func languages() {
        func isCorrected(_ text: String) -> Bool {
            var asked = false
            _ = LocalCleanup.clean(text) { _, _, _ in asked = true; return nil }
            return asked
        }
        #expect(!isCorrected("Bitte bringen Sie morgen das blaue Heft und die Schlüssel mit"))
        #expect(!isCorrected("Por favor trae mañana el cuaderno azul y las llaves"))
        for text in ["hello  team,teh hall opens at 9", "plz bring teh blu notbook", "Already clean."] { #expect(isCorrected(text), "\(text)") }
    }

    @Test("The corrector gets the text around a word, and names in capitals are not offered")
    func speller() {
        var seen = [String: (String, String)]()
        _ = LocalCleanup.clean("Ask NASA abuot it") { seen[$0] = ($1, $2); return nil }
        #expect(seen["NASA"] == nil)
        #expect(seen["abuot"]?.0 == "Ask NASA abuot" && seen["abuot"]?.1 == " it")
    }
}
