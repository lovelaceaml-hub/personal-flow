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
    ])
    func leavesAlone(_ text: String) { #expect(LocalCleanup.clean(text) == text) }

    @Test("Other languages are told apart from English, also from English with mistakes")
    func languages() {
        #expect(LocalCleanup.isInAnotherLanguage("Bitte bringen Sie morgen das blaue Heft und die Schlüssel mit"))
        #expect(LocalCleanup.isInAnotherLanguage("Por favor trae mañana el cuaderno azul y las llaves"))
        for text in ["hello  team,teh hall opens at 9", "plz bring teh blu notbook", "Already clean.", "ok"] {
            #expect(!LocalCleanup.isInAnotherLanguage(text), "\(text)")
        }
    }

    @Test("The corrector gets the text around a word, and names in capitals are not offered")
    func speller() {
        var seen = [String: (String, String)]()
        _ = LocalCleanup.clean("Ask NASA abuot it") { seen[$0] = ($1, $2); return nil }
        #expect(seen["NASA"] == nil)
        #expect(seen["abuot"]?.0 == "Ask NASA abuot" && seen["abuot"]?.1 == " it")
    }
}
