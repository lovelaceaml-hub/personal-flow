import Foundation
import Testing
@testable import PersonalFlowContracts

struct SmartFormattingPipelineTests {
    @Test func oldProfilesEnableFormattingAndPreserveChoices() throws {
        let data = Data(#"{"strength":"light","structurePrompts":true}"#.utf8)
        let profile = try JSONDecoder().decode(WritingProfile.self, from: data)
        #expect(profile.strength == .light)
        #expect(profile.structurePrompts)
        #expect(profile.smartFormatting)
        let disabled = WritingProfile(strength: .concise, smartFormatting: false)
        #expect(try JSONDecoder().decode(WritingProfile.self, from: JSONEncoder().encode(disabled)) == disabled)
    }

    @Test func spokenListsSurviveAndLiteralSnippetsStayIntact() {
        let snippet = SnippetEntry(trigger: "insert example", expansion: "New line. Do not change.")
        let raw = TextPipeline.shieldSnippets("Bullet point buy milk. Bullet point call Sam. Insert example", snippets: [snippet])
        let result = TextPipeline.formattedPass(raw.text, vocab: [], smart: true)
        let restored = TextPipeline.restoreSnippets(result.text, tokens: raw.tokens)
        #expect(result.structured)
        #expect(restored.contains("- buy milk"))
        #expect(restored.contains("- call Sam"))
        #expect(restored.contains("New line. Do not change."))
    }

    @Test func disabledFormattingPreservesLegacyBehavior() {
        let text = "Shopping list: apples, bananas, and milk."
        let result = TextPipeline.formattedPass(text, vocab: [], smart: false)
        #expect(!result.structured)
        #expect(result.text == TextPipeline.deterministicPass(text, vocab: []))
    }

    @Test func avoidsAccidentalListsAndCombinesSpokenCues() {
        for plain in ["I opened a new line of credit.", "Check the first and second options.",
                      "We need a new lineup.", "Type \"new line\" here.", "A bullet point is useful."] {
            #expect(TextPipeline.formattedPass(plain, vocab: [], smart: true).text == plain)
        }
        for (source, expected) in [
            ("Create a checklist: call Sam, send notes and get milk.", "- [ ] call Sam\n- [ ] send notes\n- [ ] get milk."),
            ("Make a numbered list: 1,000 boxes; 2.5 pounds.", "1. 1,000 boxes\n2. 2.5 pounds."),
            ("Let's start. New paragraph Are you ready question mark", "Let's start.\n\nAre you ready?"),
            ("First, buy milk. Second, let me know.", "1. buy milk.\n2. let me know.")
        ] {
            let formatted = TextPipeline.formattedPass(source, vocab: [], smart: true)
            #expect(formatted.structured)
            #expect(formatted.text == expected)
        }
    }
}
