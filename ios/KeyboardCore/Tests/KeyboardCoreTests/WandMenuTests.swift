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

    @Test func theMainStylesStandInTheMenuItself() {
        func named(_ ids: [String]) -> [ToneProfile] { ids.map { ToneProfile(id: $0, name: $0, instructions: "") } }
        let today = WandChoices(changesText: true, rewrites: named(["technical", "personal", "casual", "work", "email", "fix-grammar", "prompt-engineer"])).rewriteRows
        #expect(today.shown.map(\.id) == ["technical", "personal", "work", "email"])
        #expect(today.more.map(\.id) == ["casual", "fix-grammar", "prompt-engineer"])
        // Professional for written text, while the phone holds "work" back.
        let standIn = WandChoices(rewrites: named(["writing-professional", "personal", "email", "casual", "technical", "fix-grammar", "notes"])).rewriteRows
        #expect(standIn.shown.map(\.id) == ["writing-professional", "personal", "email", "technical"])
        // AI prompt joins them once the phone offers it.
        let later = WandChoices(rewrites: named(["work", "personal", "email", "casual", "notes", ToneProfile.promptID, "technical"])).rewriteRows
        #expect(later.shown.map(\.id) == ["work", "personal", "email", ToneProfile.promptID, "technical"])
        #expect(WandChoices(rewrites: named(["casual", "mine"])).rewriteRows.shown.count == 2)
        // With all of them hidden, the others do not stand behind an empty list.
        #expect(WandChoices(rewrites: named(["a", "b", "c", "d", "e", "f", "g"])).rewriteRows.shown.count == 7)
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
