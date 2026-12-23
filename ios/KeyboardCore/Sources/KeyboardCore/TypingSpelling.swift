#if canImport(UIKit)
import UIKit

/// One entry per keyboard instance. The suggestion bar and word boundary share
/// the same evidence. Nothing is written to disk or carried across fields.
@MainActor
final class TypingSpelling {
    private let checker = UITextChecker()
    private var currentWord: String?
    private var guesses: [String]?
    private var completions: [String]?
    private var assessment: (document: KeyboardDocument, context: String, automaticInitial: Bool, evidence: [TapCalibration.Evidence], level: CorrectionLevel, protected: Set<String>, result: TapCorrection.Ranking?)?

    func reset() {
        currentWord = nil
        guesses = nil
        completions = nil
        assessment = nil
    }

    private func begin(_ word: String) {
        if currentWord != word {
            reset()
            currentWord = word
        }
    }

    private func known(_ word: String) -> Bool {
        if TypingLexicon.frequency(word) != nil { return true }
        let range = NSRange(location: 0, length: word.utf16.count)
        return checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0,
                                              wrap: false, language: "en_US").location == NSNotFound
    }

    func spellingGuesses(_ word: String) -> [String] {
        begin(word)
        if let guesses { return guesses }
        let range = NSRange(location: 0, length: word.utf16.count)
        let words = checker.guesses(forWordRange: range, in: word, language: "en_US") ?? []
        guesses = words
        return words
    }

    func systemCompletions(_ word: String) -> [String] {
        begin(word)
        if let completions { return completions }
        let range = NSRange(location: 0, length: word.utf16.count)
        let words = checker.completions(forPartialWordRange: range, in: word, language: "en_US") ?? []
        completions = words
        return words
    }

    func ranking(for word: String, before: String, document: KeyboardDocument,
                 automaticInitial: Bool, evidence: [TapCalibration.Evidence],
                 privateTyping: Bool, protected: Set<String>, level: CorrectionLevel) -> TapCorrection.Ranking? {
        begin(word)
        guard word.count >= TapCorrection.minimumLength(for: word), !document.hasSelection else { return nil }
        let context = String(before.suffix(112))
        let personal: Set<String> = privateTyping ? [] : protected
        let samples = privateTyping ? [] : evidence
        if let assessment, assessment.document.sameInsertionPoint(as: document),
           assessment.context == context, assessment.automaticInitial == automaticInitial,
           assessment.evidence == samples, assessment.level == level, assessment.protected == personal {
            return assessment.result
        }
        let result = SentenceCorrection.ranked(for: word, before: context, after: document.after,
                                                personalWords: personal)
            ?? TapCorrection.ranked(for: word, before: context, after: document.after,
                                    candidates: spellingGuesses(word),
                                    personalWords: personal, level: level, automaticInitial: automaticInitial,
                                    evidence: samples, isKnownWord: known)
        assessment = (document, context, automaticInitial, samples, level, personal, result)
        return result
    }
}
#endif
