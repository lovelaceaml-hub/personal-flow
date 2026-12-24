import Foundation

/// Things a rewrite may not touch that show without reading clauses. Each was a changed meaning that the rest of the check let through.
enum StyleExact {
    static func refusal(_ source: String, _ written: String) -> StyleRefusal? {
        if codes(source) != codes(written) || sizes(source) != sizes(written) || parts(source) != parts(written) || losesRepeat(source, written) || losesRepeat(written, source) { return .number }
        let said = sentences(source), out = sentences(written)
        if hasTurnedDay(said, out) { return .negation }
        if hasFreedClause(said, out) { return .condition }
        if hasLostDoubt(said, out) { return .doubt }
        if hasTakenOver(said, out) { return .promise }
        if hasSoftenedDuty(said, out) || hasTurnedFreedom(said, out) || hasTurnedFreedom(out, said) { return .strength }
        if hasTurnedSwitch(source, written) || hasSharedPerson(source, written) { return .meaning }
        return nil
    }

    private struct Sentence {
        let sentence: StylePatch.Sentence, words: [String], subjects: Set<String>
        var text: String { sentence.text }
        var asks: Bool { text.hasSuffix("?") }
    }

    private static func sentences(_ text: String) -> [Sentence] {
        StylePatch.sentences(text).map { sentence in
            let words = StyleGuard.Speech(sentence.text).texts
            return Sentence(sentence: sentence, words: words, subjects: Set(words.filter { !StyleGuard.small.contains($0) }.map(StyleGuard.root)))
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

    /// "Double seven" is said for "seven seven".
    private static func inDigits(_ text: String) -> String {
        let digits = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"].enumerated().reduce(text) {
            $0.replacingOccurrences(of: "(?i)\\b\($1.element)\\b", with: "\($1.offset)", options: .regularExpression)
        }
        return digits.replacingOccurrences(of: #"(?i)\bdouble (\d)\b"#, with: "$1 $1", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\btriple (\d)\b"#, with: "$1 $1 $1", options: .regularExpression)
    }

    /// "Your locker is 7 7" and "the seat is 14 C C": a digit or letter said twice is part of the code. "We need two, two chairs" goes on with what it counts.
    private static func losesRepeat(_ one: String, _ other: String) -> Bool {
        let repeated = found(#"(?i)(?<![\p{L}\d.:'’$€£-])([\d[b-hj-z]])(?:(?:, ?| |-)\1)+(?![\p{L}\d:'’%]|\.\d|,? (?!and\b|or\b|but\b|hash\b|star\b|pound\b|[\p{L}\d](?![\p{L}\d'’]))[\p{L}\d])"#, inDigits(one))
        guard !repeated.isEmpty else { return false }
        func joined(_ text: String) -> String { text.lowercased().replacingOccurrences(of: "[ ,-]", with: "", options: .regularExpression) }
        let all = joined(inDigits(other))
        return !repeated.allSatisfy { all.contains(joined($0)) }
    }

    /// "Half a tablet", "one and a half scoops" and "a quarter of the money", as numbers. "Half past three" is a time.
    private static func parts(_ text: String) -> Set<String> {
        var plain = inDigits(text).lowercased()
        for (sign, words) in [("½", " and a half"), ("¼", " and a quarter"), ("¾", " and 3 quarters")] {
            plain = plain.replacingOccurrences(of: "(\\d) ?\(sign)", with: "$1\(words)", options: .regularExpression)
                .replacingOccurrences(of: sign, with: words.replacingOccurrences(of: " and a ", with: "").replacingOccurrences(of: " and ", with: "") + " of")
        }
        plain = plain.replacingOccurrences(of: #"(\d) 1/2\b"#, with: "$1 and a half", options: .regularExpression)
            .replacingOccurrences(of: #"(?<![\d/])1/2\b"#, with: "half of", options: .regularExpression)
            .replacingOccurrences(of: #"\b(\d+)(?:\.5\b| point 5\b)"#, with: "$1 and a half", options: .regularExpression)
        var out: Set<String> = []
        for match in plain.matches(of: /\b(\p{L}+|\d+)(?: (\p{L}+))? and (?:a (half|quarter)|(3) quarters)\b/) {
            // "An hour and a half", "2 hours and a half", "2 and a half hours".
            let first = String(match.1), second = match.2.map(String.init)
            let whole = ["a", "an"].contains(first) ? "1" : first.first?.isNumber == true ? first : second ?? first
            out.insert(whole + " " + (match.3.map(String.init) ?? "3 quarters"))
        }
        if plain.contains(/\bhalf[ -](?:an?|the|of|my|our|your|his|her|their|this|that|these|those|hour|day|dozen|pound|cup|mile|tablet|pill|teaspoon|tablespoon|liter|litre|kilo|page)\b/) { out.insert("half") }
        if plain.contains(/\b(?:a|1) quarter of (?!\d)/) { out.insert("quarter") }
        if has(plain, #"(?<!and )\b3 quarters\b"#) { out.insert("3 quarters") }
        if plain.contains(/\b(?:a|1) third of\b/) { out.insert("third") }
        if plain.contains(/\b2 thirds\b/) { out.insert("2 thirds") }
        return out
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
        func isUnsure(_ sentence: Sentence) -> Bool { !kept.isDisjoint(with: sentence.words) || has(sentence.text, #"\b(?:about|around) (?:\$|£|€)?(?:\d|(?:\#(StyleMeaning.numberWords.joined(separator: "|")))\b)"#) }
        let doubtful = said.indices.filter { !said[$0].asks && (!doubts.isDisjoint(with: said[$0].words) || said[$0].text.range(of: #"(?<!\b[Yy]ou) may (?!be able)\p{Ll}"#, options: .regularExpression) != nil) }
        guard !doubtful.isEmpty else { return false }
        guard out.contains(where: isUnsure) else { return true }
        // "They may not know. We should fix it." with "they do not know": the "should" belongs to another sentence.
        guard let partners = StylePatch.partners(said.map(\.text), out.map(\.sentence)) else { return false }
        return doubtful.contains { !partners[$0].isEmpty && !partners[$0].contains { isUnsure(out[$0]) } }
    }

    /// "Bring the ladder" is no "I will bring the ladder", and "ring Tessa" no "I rang Tessa". The clause check takes both for "bringing".
    private static func hasTakenOver(_ said: [Sentence], _ out: [Sentence]) -> Bool {
        let done = #"(?:\b(?:i|we|he|she|they)|['’]ll|\bwill) (?:bring|ring|sing)\b|\b(?:brought|rang|sang)\b"#
        return said.contains { sentence in
            guard has(sentence.text, #"^(?:(?:please|and|so|okay|um|uh|oh|hey),? )*(?:bring|ring|sing)\b"#), !has(sentence.text, done), let match = origin(sentence, out) else { return false }
            return has(match.text, done)
        }
    }

    /// "You don't have to call him" leaves it open. "Don't call him", "you must not" and "you can't" do not.
    private static func hasTurnedFreedom(_ one: [Sentence], _ other: [Sentence]) -> Bool {
        func isFree(_ sentence: Sentence) -> Bool {
            has(sentence.text, #"\b(?:(?:do|does|did|would|will|wo)(?:n['’]?t| not) (?:\p{L}+ )?(?:have|need) to|need(?:n['’]?t| not)|no need|not (?:necessary|required|obliged)|unnecessary|optional)\b"#)
        }
        return one.contains { sentence in
            guard isFree(sentence), let match = origin(sentence, other), !isFree(match) else { return false }
            return has(match.text, #"\b(?:(?:do|does|did|must|may|can|could|should|shall|will|would|is|are)(?:n['’]?t| not)|cannot|can['’]t|won['’]t|never)\b"#)
        }
    }

    /// "The boiler was repaired. The boiler is leaking again." without the second one: none of the words that only this sentence has is in the
    /// rewrite, and no word that means the same. A greeting and the reason for writing may go in a style that cuts them.
    static func losesSentence(_ source: String, _ written: String, cuts: Bool) -> Bool {
        let said = sentences(source), out = sentences(written)
        guard said.count > 1 else { return false }
        func meanings(_ sentence: Sentence) -> Set<String> { sentence.subjects.reduce(into: []) { all, root in all.insert(root); all.formUnion((StyleWords.groups[root] ?? []).map { "#\($0)" }) } }
        let written = out.reduce(into: Set<String>()) { $0.formUnion(meanings($1)) }
        // "Note to self", "Right, grocery run", "Hope you're well" and "Thanks so much".
        let lead = #"^(?:(?:so|and|well|um|uh|oh|okay|anyway)\b,? )*(?:(?:hey|hi|hello|dear|mom|dad|right|alright|note|reminder|here['’]s|quick|thanks|thank you|best|love|regards|cheers|(?:warm|kind|many) regards)\b|(?:i )?hope (?:you|this|all)|(?:i )?(?:just )?want(?:ed)? to (?:check|let|say|ask|follow|touch)|just (?:checking|following))"#
        // Numbers come back as digits, and they are compared by themselves.
        func isAmount(_ word: String) -> Bool { word.contains(where: \.isNumber) || StyleMeaning.numberWords.contains(word) || ["first", "second", "third", "dollar", "dollars", "pound", "pounds", "euro", "euros", "percent"].contains(word) }
        return said.indices.contains { index in
            if cuts, has(said[index].text, lead) { return false }
            let others = said.indices.filter { $0 != index }.reduce(into: Set<String>()) { $0.formUnion(meanings(said[$1])) }
            let own = said[index].subjects.filter { root in !others.contains(root) && !isAmount(root) && Set((StyleWords.groups[root] ?? []).map { "#\($0)" }).isDisjoint(with: others) }
            return !own.isEmpty && meanings(Sentence(sentence: said[index].sentence, words: [], subjects: own)).isDisjoint(with: written)
        }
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
