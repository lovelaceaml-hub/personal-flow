import Testing
@testable import PersonalFlowContracts

@Suite("Clean up on the device")
struct LocalCleanupTests {
    @Test("Spacing, punctuation, repeats and capitals")
    func tidies() {
        #expect(LocalCleanup.clean("hello  team,we meet at 7:30 PM.please bring the the notes and i will too")
            == "Hello team, we meet at 7:30 PM. Please bring the notes and I will too")
        #expect(LocalCleanup.clean("Already clean.") == "Already clean.")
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
