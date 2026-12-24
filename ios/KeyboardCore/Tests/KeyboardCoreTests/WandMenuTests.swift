@testable import KeyboardCore
import PersonalFlowContracts
import Testing

struct WandMenuTests {
    private let styles = ["auto", "exact", "email"].map { ToneProfile(id: $0, name: $0.capitalized, instructions: "", freedom: .light) }

    @Test func withoutTextTheMenuIsTheDictationStyles() {
        let choices = WandChoices(dictationStyles: styles, dictationID: "email")
        #expect(!choices.changesText && !choices.isEmpty)
        #expect(choices.dictationName == "Email")
    }

    @Test func thereIsNoMenuWithoutTextAndWithoutDictation() {
        #expect(WandChoices().isEmpty)
        #expect(!WandChoices(changesText: true).isEmpty)
    }

    /// The menu is only built again when one of these changed, so it may not miss one.
    @Test func everyChangeOfAChoiceIsSeen() {
        let choices = WandChoices(dictationStyles: styles)
        #expect(choices == WandChoices(dictationStyles: styles))
        #expect(choices != WandChoices(changesText: true, dictationStyles: styles))
        #expect(choices != WandChoices(rewrites: styles, dictationStyles: styles))
        #expect(choices != WandChoices(dictationStyles: styles, dictationID: "exact"))
        #expect(choices != WandChoices(dictationStyles: styles, dictation: .thisOne(canKeep: false)))
        #expect(WandChoices(dictation: .thisOne(canKeep: false)) != WandChoices(dictation: .thisOne(canKeep: true)))
    }
}
