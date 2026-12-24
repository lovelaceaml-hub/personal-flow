import Foundation

/// Things a rewrite may not touch that show without reading clauses. Each was a changed meaning that the rest of the check let through.
enum StyleExact {
    static func refusal(_ source: String, _ written: String) -> StyleRefusal? {
        if codes(source) != codes(written) || sizes(source) != sizes(written) { return .number }
        let said = sentences(source), out = sentences(written)
        if hasTurnedDay(said, out) { return .negation }
        if hasFreedClause(said, out) { return .condition }
        if hasLostDoubt(said, out) { return .doubt }
        if hasSoftenedDuty(said, out) { return .strength }
        if hasTurnedSwitch(source, written) || hasSharedPerson(source, written) { return .meaning }
        return nil
    }

    private struct Sentence {
        let text: String, words: [String], subjects: Set<String>
        var asks: Bool { text.hasSuffix("?") }
    }

    private static func sentences(_ text: String) -> [Sentence] {
        StylePatch.sentences(text).map { sentence in
            let words = StyleGuard.Speech(sentence.text).texts
            return Sentence(text: sentence.text, words: words, subjects: Set(words.filter { !StyleGuard.small.contains($0) }.map(StyleGuard.root)))
        }
    }

    /// The spoken sentence that a written one has the most in common with.
    private static func origin(_ sentence: Sentence, _ said: [Sentence]) -> Sentence? {
        said.map { ($0, $0.subjects.intersection(sentence.subjects).count) }.filter { $0.1 > 0 }.max { $0.1 < $1.1 }?.0
    }

    private static func has(_ text: String, _ pattern: String) -> Bool { text.range(of: "(?i)" + pattern, options: .regularExpression) != nil }

    private static func found(_ pattern: String, _ text: String) -> [String] {
        (try? NSRegularExpression(pattern: pattern))?.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map { (text as NSString).substring(with: $0.range) } ?? []
    }

    // MARK: - Digits

    private static func inDigits(_ text: String) -> String {
        ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"].enumerated().reduce(text) {
            $0.replacingOccurrences(of: "(?i)\\b\($1.element)\\b", with: "\($1.offset)", options: .regularExpression)
        }
    }

    /// "4 4 7 1", "4, 4, 7, 1" and "two two five" lose no digit and get none. Three or more numbers in a row are one code.
    private static func codes(_ text: String) -> [String] {
        found(#"(?<![\d.:$€£-])\d+(?:(?:,? |-)\d+){2,}(?![\d:]|\.\d)"#, inDigits(text)).map { $0.filter(\.isNumber) }.sorted()
    }

    /// "40 by 30 by 30" has three sides.
    private static func sizes(_ text: String) -> [String] {
        found(#"(?i)\d+(?:\.\d+)?(?: ?(?:by|x|×) ?\d+(?:\.\d+)?)+"#, inDigits(text)).map { $0.replacingOccurrences(of: " ?(?:by|x|×) ?", with: "x", options: [.regularExpression, .caseInsensitive]) }.sorted()
    }

    // MARK: - Sentences

    /// "I'm not coming on Friday. I'm coming on Sunday." with the "not" at the other day.
    private static func hasTurnedDay(_ said: [Sentence], _ out: [Sentence]) -> Bool {
        func denied(_ sentences: [Sentence]) -> [String: Set<Bool>] {
            sentences.reduce(into: [:]) { days, sentence in
                let mine = Set(sentence.words.filter(StyleGuard.isDay))
                guard mine.count == 1, let day = mine.first else { return }
                days[day, default: []].insert(!Set(sentence.words).isDisjoint(with: ["not", "no", "never", "nobody", "nothing", "none", "without"]))
            }
        }
        let before = denied(said), after = denied(out)
        let turned = before.keys.filter { day in after[day].map { $0.count == 1 && before[day]?.count == 1 && $0 != before[day] } ?? false }
        return turned.contains { before[$0] == [true] } && turned.contains { before[$0] == [false] }
    }

    /// "If it's gone by Monday she goes back to school, and you can stop the pills" in two sentences lets her stop them anyway.
    private static func hasFreedClause(_ said: [Sentence], _ out: [Sentence]) -> Bool {
        let person = "(?:you|i|we|he|she|they|it|there|[A-Z][a-z]+)"
        for sentence in said {
            guard let start = sentence.text.range(of: #"(?i)^(?:(?:so|and|but|okay|um|uh|also|oh),? )*(?:if|unless|when|until|once)\b"#, options: .regularExpression),
                  let link = sentence.text.range(of: ", (?:and|then|so) (?=(?i:\(person))\\b)", options: .regularExpression, range: start.upperBound..<sentence.text.endIndex) else { continue }
            let rest = StyleGuard.Speech(String(sentence.text[link.upperBound...])).texts.prefix(8)
            let own = Set(rest.filter { !StyleGuard.small.contains($0) }.map(StyleGuard.root)), first = rest.first
            guard !own.isEmpty else { continue }
            for index in out.indices.dropFirst() where out[index].words.first == first && has(out[index - 1].text, #"\b(?:if|unless|when|until|once)\b"#) && !own.isDisjoint(with: out[index].subjects) { return true }
        }
        return false
    }

    /// "He might not know" and "he does not know", "it'll probably be her" and "it'll be her".
    private static func hasLostDoubt(_ said: [Sentence], _ out: [Sentence]) -> Bool {
        let doubts: Set<String> = ["might", "maybe", "perhaps", "possibly", "probably", "presumably", "supposedly", "apparently"]
        let kept = doubts.union(["may", "likely", "could", "should", "think", "guess", "believe", "suppose", "expect", "hope", "seem", "seems", "appears", "unsure", "sure", "potentially", "chance",
                                 "roughly", "approximately", "whether", "possible", "unlikely", "considering"])
        return said.contains { !$0.asks && !doubts.isDisjoint(with: $0.words) } && !out.contains { !kept.isDisjoint(with: $0.words) || has($0.text, #"\b(?:about|around) (?:\$|£|€)?(?:\d|(?:\#(StyleMeaning.numberWords.joined(separator: "|")))\b)"#) }
    }

    /// "You must call the bank" is no question, and neither is "don't tell Omar" or a note to oneself.
    private static func hasSoftenedDuty(_ said: [Sentence], _ out: [Sentence]) -> Bool {
        out.contains { sentence in
            guard sentence.asks, has(sentence.text, #"\b(?:can|could|would|will) (?:you|we|i)\b"#), let from = origin(sentence, said), !from.asks else { return false }
            // "Don't move it, can you translate that" asks as well.
            guard !has(from.text, #"\b(?:can|could|would|will) you\b"#) else { return false }
            return has(from.text, #"\b(?:must|have to|has to|got to|gotta|(?:you|we|i) need to|remember to|remind me|don['’]?t forget|note to self)\b"#)
                || has(from.text, #"^(?:(?:and|but|so|also|please|um|oh),? )*(?:do not|don['’]t|never)\b"#)
        }
    }

    // MARK: - Words

    /// "Turn it on" and "turn it off".
    private static func hasTurnedSwitch(_ source: String, _ written: String) -> Bool {
        func ways(_ text: String) -> Set<String> { Set(text.lowercased().matches(of: /\b(?:turn|turned|switch|switched|leave|left|keep|kept)\b(?: [\p{L}'’]+){0,3}? (on|off)\b/).map { String($0.1) }) }
        let said = ways(source), out = ways(written)
        return said.count == 1 && out.count == 1 && said != out
    }

    /// "I'll call you, you bring the salad" is not "I'll call you and bring the salad", and "ask her, her brother can" is not "ask her brother".
    private static func hasSharedPerson(_ source: String, _ written: String) -> Bool {
        let out = StyleGuard.Speech(written).texts.joined(separator: " ")
        return source.matches(of: /\b(\p{L}+) (you|her|him|them|it|us), (\2) (\p{L}+)/.ignoresCase()).contains { match in
            let before = match.1.lowercased(), person = match.2.lowercased(), next = match.4.lowercased()
            guard !["can", "could", "would", "will", "do", "did", "if", "that", "and", "are", "is", "when", "as", "have", "should"].contains(before) else { return false }
            return " \(out) ".contains(" \(person) and \(next) ") || person == "her" && " \(out) ".contains(" \(before) her \(next) ")
        }
    }
}
