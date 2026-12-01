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

@Suite("Full-recording pass after a live OpenAI stream")
struct FullPassChoiceTests {
    let live = TranscriptionResult(text: "Hitting the Spacebar And If you can put a way to Open.", model: "gpt-4o-transcribe+realtime", durationMS: 900)

    @Test func fullPassWinsWhenItKeepsMoreWords() {
        let full = TranscriptionResult(text: "I keep missing the spacebar, and if you can put a way to open it.", model: "gpt-4o-transcribe", durationMS: 1800)
        let pick = DictationCoordinator.preferFullPass(live: live, full: full, extraMS: 1800)
        #expect(pick.text.hasPrefix("I keep missing"))
        #expect(pick.model == "gpt-4o-transcribe+fullpass")
        #expect(pick.durationMS == 2700)
    }

    @Test func liveTextKeptWhenFullPassIsShorterOrEmpty() {
        let short = TranscriptionResult(text: "Hitting the spacebar.", model: "gpt-4o-transcribe", durationMS: 1)
        #expect(DictationCoordinator.preferFullPass(live: live, full: short, extraMS: 1) == live)
        let empty = TranscriptionResult(text: "  ", model: "gpt-4o-transcribe", durationMS: 1)
        #expect(DictationCoordinator.preferFullPass(live: live, full: empty, extraMS: 1) == live)
    }
}
