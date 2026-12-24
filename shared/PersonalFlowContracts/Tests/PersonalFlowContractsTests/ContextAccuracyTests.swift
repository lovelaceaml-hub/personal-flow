import Foundation
import Testing
@testable import PersonalFlowContracts

@Suite("Context-aware recognition and correction")
struct ContextAccuracyTests {
    let name = VocabEntry(wrong: "", correct: "Wexcombridge")
    let taught = VocabEntry(wrong: "card in medicine", correct: "CardinuMedicine")
    let starred = VocabEntry(wrong: "", correct: "Dada", starred: true)
    let plain = VocabEntry(wrong: "", correct: "Marklane")

    @Test func boostIncludesContextStarredAndTaughtOnly() {
        let hint = TextPipeline.recognitionBoostHint([name, taught, starred, plain], in: "")
        #expect(hint.contains("CardinuMedicine"))
        #expect(hint.contains("Dada"))
        #expect(!hint.contains("Wexcombridge"))
        #expect(!hint.contains("Marklane"))
    }

    @Test func boostPutsContextTermsFirst() {
        let hint = TextPipeline.recognitionBoostHint([taught, plain], in: "Thanks, Marklane")
        #expect(hint.hasPrefix("Marklane"))
    }

    @Test func misheardNameIsASoundAlike() {
        #expect(TextPipeline.rawHasSoundAlike(of: name, in: "we read about wex com bridge today"))
        #expect(TextPipeline.rawHasSoundAlike(of: taught, in: "I work at card in medicine"))
    }

    @Test func unrelatedTextIsNotASoundAlike() {
        #expect(!TextPipeline.rawHasSoundAlike(of: name, in: "clean the hallway and feed the cat"))
        #expect(!TextPipeline.rawHasSoundAlike(of: plain, in: "I mark it"))
    }

    @Test func guardAllowsFixingAMisheardNameButNotInventingOne() {
        let fixed = TextPipeline.insertedVocabularyTerms([name], raw: "we read about wex com bridge", output: "We read about Wexcombridge.")
        #expect(fixed.isEmpty)
        let invented = TextPipeline.insertedVocabularyTerms([name], raw: "clean the hallway", output: "Clean the hallway, Wexcombridge.")
        #expect(invented == ["Wexcombridge"])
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
