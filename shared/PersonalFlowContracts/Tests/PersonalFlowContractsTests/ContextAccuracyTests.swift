import Foundation
import Testing
@testable import PersonalFlowContracts

@Suite("Context-aware recognition and correction")
struct ContextAccuracyTests {
    let name = VocabEntry(wrong: "", correct: "Ahnsahnghong")
    let taught = VocabEntry(wrong: "opt to medicine", correct: "OptimuMedicine")
    let starred = VocabEntry(wrong: "", correct: "Zion", starred: true)
    let plain = VocabEntry(wrong: "", correct: "Lovelace")

    @Test func boostIncludesContextStarredAndTaughtOnly() {
        let hint = TextPipeline.recognitionBoostHint([name, taught, starred, plain], in: "")
        #expect(hint.contains("OptimuMedicine"))
        #expect(hint.contains("Zion"))
        #expect(!hint.contains("Ahnsahnghong"))
        #expect(!hint.contains("Lovelace"))
    }

    @Test func boostPutsContextTermsFirst() {
        let hint = TextPipeline.recognitionBoostHint([taught, plain], in: "Thanks, Lovelace")
        #expect(hint.hasPrefix("Lovelace"))
    }

    @Test func misheardNameIsASoundAlike() {
        #expect(TextPipeline.rawHasSoundAlike(of: name, in: "we read about ahn sahng hong today"))
        #expect(TextPipeline.rawHasSoundAlike(of: taught, in: "I work at opt to medicine"))
    }

    @Test func unrelatedTextIsNotASoundAlike() {
        #expect(!TextPipeline.rawHasSoundAlike(of: name, in: "clean the hallway and feed the cat"))
        #expect(!TextPipeline.rawHasSoundAlike(of: plain, in: "I love it"))
    }

    @Test func guardAllowsFixingAMisheardNameButNotInventingOne() {
        let fixed = TextPipeline.insertedVocabularyTerms([name], raw: "we read about ahn sahng hong", output: "We read about Ahnsahnghong.")
        #expect(fixed.isEmpty)
        let invented = TextPipeline.insertedVocabularyTerms([name], raw: "clean the hallway", output: "Clean the hallway, Ahnsahnghong.")
        #expect(invented == ["Ahnsahnghong"])
    }

    @Test func keyboardWindowRedactsAndCaps() {
        let key = "sk-ant-" + String(repeating: "a", count: 30)
        let out = ReferenceContextPolicy.keyboardWindow(before: String(repeating: "x", count: 900) + " key " + key, after: " tail")
        #expect(!out.contains(key))
        #expect((out as NSString).length <= ReferenceContextPolicy.maxCharacters)
        #expect(ReferenceContextPolicy.keyboardWindow(before: nil, after: "  ").isEmpty)
    }
}
