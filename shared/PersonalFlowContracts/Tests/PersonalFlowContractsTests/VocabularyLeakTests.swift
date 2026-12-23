import Foundation
import Testing
@testable import PersonalFlowContracts

@Suite("Dictionary terms never leak into dictations")
struct VocabularyLeakTests {
    let vocab = [
        VocabEntry(wrong: "wex bridge", correct: "Wexcombridge"),
        VocabEntry(wrong: "cardinal medicine", correct: "CardinuMedicine"),
        VocabEntry(wrong: "gregory marklane", correct: "Gregory Marklane"),
        VocabEntry(wrong: "work email", correct: "someone@example.com"),
    ]

    @Test("Emails are never handed to a model as terms")
    func emailsExcluded() {
        let hint = TextPipeline.vocabularyHint(vocab)
        #expect(!hint.contains("@"))
        #expect(hint.contains("Wexcombridge"))
    }

    @Test("Polisher only sees terms the transcript contains")
    func relevantOnly() {
        let hint = TextPipeline.relevantVocabularyHint(vocab, in: "I work at cardinal medicine today")
        #expect(hint == "CardinuMedicine")
        #expect(TextPipeline.relevantVocabularyHint(vocab, in: "see you tomorrow").isEmpty)
    }

    @Test("Names added by the model are detected")
    func insertedDetected() {
        let raw = "see you tomorrow"
        let out = "See you tomorrow. Gregory Marklane is an employee at CardinuMedicine."
        let hits = TextPipeline.insertedVocabularyTerms(vocab, raw: raw, output: out)
        #expect(Set(hits) == ["Gregory Marklane", "CardinuMedicine"])
        #expect(TextPipeline.insertedVocabularyTerms(vocab, raw: "ask Wexcombridge", output: "Ask Wexcombridge.").isEmpty)
    }
}
