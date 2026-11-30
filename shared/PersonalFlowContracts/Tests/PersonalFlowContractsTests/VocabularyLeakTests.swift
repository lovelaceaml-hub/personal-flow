import Foundation
import Testing
@testable import PersonalFlowContracts

@Suite("Dictionary terms never leak into dictations")
struct VocabularyLeakTests {
    let vocab = [
        VocabEntry(wrong: "anse hong", correct: "Ahnsahnghong"),
        VocabEntry(wrong: "optimal medicine", correct: "OptimuMedicine"),
        VocabEntry(wrong: "anthony lovelace", correct: "Anthony Lovelace"),
        VocabEntry(wrong: "work email", correct: "someone@example.com"),
    ]

    @Test("Emails are never handed to a model as terms")
    func emailsExcluded() {
        let hint = TextPipeline.vocabularyHint(vocab)
        #expect(!hint.contains("@"))
        #expect(hint.contains("Ahnsahnghong"))
    }

    @Test("Polisher only sees terms the transcript contains")
    func relevantOnly() {
        let hint = TextPipeline.relevantVocabularyHint(vocab, in: "I work at optimal medicine today")
        #expect(hint == "OptimuMedicine")
        #expect(TextPipeline.relevantVocabularyHint(vocab, in: "see you tomorrow").isEmpty)
    }

    @Test("Names added by the model are detected")
    func insertedDetected() {
        let raw = "see you tomorrow"
        let out = "See you tomorrow. Anthony Lovelace is an employee at OptimuMedicine."
        let hits = TextPipeline.insertedVocabularyTerms(vocab, raw: raw, output: out)
        #expect(Set(hits) == ["Anthony Lovelace", "OptimuMedicine"])
        #expect(TextPipeline.insertedVocabularyTerms(vocab, raw: "ask Ahnsahnghong", output: "Ask Ahnsahnghong.").isEmpty)
    }
}
