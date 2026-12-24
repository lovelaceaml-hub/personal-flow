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

    @Test("The corrector gets the text around a word, and names in capitals are not offered")
    func speller() {
        var seen = [String: (String, String)]()
        _ = LocalCleanup.clean("Ask NASA abuot it") { seen[$0] = ($1, $2); return nil }
        #expect(seen["NASA"] == nil)
        #expect(seen["abuot"]?.0 == "Ask NASA abuot" && seen["abuot"]?.1 == " it")
    }
}
