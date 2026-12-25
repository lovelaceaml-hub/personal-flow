#if canImport(UIKit)
import UIKit

/// One entry per keyboard instance. The suggestion bar and word boundary share
/// the same evidence. Nothing is written to disk or carried across fields.
@MainActor
final class TypingSpelling {
    private let checker = UITextChecker()
    private var currentWord: String?
    private var completions: [String]?
    private var assessment: (document: KeyboardDocument, context: String, automaticInitial: Bool, evidence: [TapCalibration.Evidence], level: CorrectionLevel, protected: Set<String>, result: TapCorrection.Ranking?)?

    func reset() {
        currentWord = nil
        completions = nil
        assessment = nil
    }

    private func begin(_ word: String) {
        if currentWord != word {
            reset()
            currentWord = word
        }
    }

    /// Only the checker decides. The frequency list has common slips too, such as "te".
    private func known(_ word: String) -> Bool {
        let range = NSRange(location: 0, length: word.utf16.count)
        return checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0,
                                              wrap: false, language: "en_US").location == NSNotFound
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
        guard !word.isEmpty, !document.hasSelection else { return nil }
        let context = String(before.suffix(112))
        let personal: Set<String> = privateTyping ? [] : protected
        if let assessment, assessment.document.sameInsertionPoint(as: document),
           assessment.context == context, assessment.automaticInitial == automaticInitial,
           assessment.evidence == evidence, assessment.level == level, assessment.protected == personal {
            return assessment.result
        }
        let result = SentenceCorrection.ranked(for: word, before: context, after: document.after,
                                                personalWords: personal)
            ?? TapCorrection.ranked(for: word, before: context, after: document.after,
                                    personalWords: personal, level: level, automaticInitial: automaticInitial,
                                    evidence: evidence, isKnownWord: known)
        assessment = (document, context, automaticInitial, evidence, level, personal, result)
        return result
    }
}
#endif
