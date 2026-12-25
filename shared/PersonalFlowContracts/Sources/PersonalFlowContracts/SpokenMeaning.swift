import Foundation

/// What light cleanup may not lose or add, beyond digits and "not": days, names, "nobody" and "only", counted things, whole
/// stretches of the text, and the question that was asked.
extension TextPipeline {
    /// The words that show the change, in lower case. Empty when there is none.
    static func changedMeaning(source: String, written: String, vocab: [VocabEntry] = []) -> Set<String> {
        let source = plainQuotes(source), written = plainQuotes(written), ns = source as NSString
        let corrections = SpokenCorrection.takenBack(in: source, by: written)
        func isTakenBack(_ location: Int) -> Bool { corrections.contains { NSLocationInRange(location, $0.range) } }
        let said = spokenWords(source), after = spokenWords(written)
        let firm = said.filter { !isTakenBack($0.location) }
        let before = Set(said.map(\.word)), left = Set(after.map(\.word))
        var changed: Set<String> = []

        // Days. A misheard "wensday" is the day that begins the same way.
        func day(_ word: String) -> String? {
            let word = word.hasSuffix("'s") ? String(word.dropLast(2)) : word
            guard StyleGuard.isDay(word) || word.hasSuffix("day") || shortDays.contains(word) else { return nil }
            return word.hasPrefix("wen") ? "wed" : word.hasPrefix("tmr") ? "tom" : String(word.prefix(3))
        }
        let begun = Set(before.compactMap(day))
        changed.formUnion(left.filter { StyleGuard.isDay($0) && !begun.contains(String($0.prefix(3))) })
        let shown = Set(left.compactMap(day))
        changed.formUnion(firm.map(\.word).filter { StyleGuard.isDay($0) && !shown.contains(String($0.prefix(3))) })

        // Names. One that was misheard may be spelled another way when the word it stands for is gone.
        let gone = before.subtracting(left), new = left.subtracting(before)
        let heard = said.map(\.word).joined(), kept = after.map(\.word).joined()
        func isRespelled(_ name: String, from others: Set<String>) -> Bool {
            others.contains { $0.first == name.first || $0.dropFirst() == name.dropFirst() ? levenshtein($0, name) <= max(1, name.count / 3) : false }
        }
        for name in StyleGuard.names(in: written) where !heard.contains(name) && !isRespelled(name, from: gone)
            && !vocab.contains(where: { $0.correct.lowercased().contains(name) && rawHasSoundAlike(of: $0, in: source) }) { changed.insert(name) }
        for name in StyleGuard.names(in: source) where !kept.contains(name) && !isRespelled(name, from: new) {
            if firm.contains(where: { $0.word.hasPrefix(name) }) && !vocab.contains(where: { countTerm($0.correct.lowercased(), in: written.lowercased()) > 0 }) { changed.insert(name) }
        }

        // "Nobody may use the door" and "only call if it is late".
        func count(_ text: String) -> [String: Int] { Dictionary(matches(limitWords, text.lowercased()).map { ($0 == "no one" ? "nobody" : $0, 1) }, uniquingKeysWith: +) }
        // "Nobody picked up, nobody called me back" may become "nobody picked up or called me back".
        let joined = withoutRepeats(source).replacingOccurrences(of: #"(?i)\b(nobody|no one|none|nothing|nowhere|only|unless|except)\b(?=[^.!?\n]*\b\1\b)"#, with: "", options: .regularExpression)
        let all = count(source), once = count(joined), now = count(written)
        let back = count(SpokenCorrection.excused(limitWords, in: source.lowercased(), by: written).joined(separator: "\n"))
        for word in Set(all.keys).union(now.keys) {
            let isSwapped = word == "only" && after.count { $0.word == "just" } > said.count { $0.word == "just" }
            if now[word, default: 0] > all[word, default: 0] || once[word, default: 0] - now[word, default: 0] > back[word, default: 0] && !isSwapped { changed.insert(word) }
        }

        // "Three chairs and two tables" may not become "chairs and tables". "One" is mostly a word.
        let normal = SpokenNumbers.normalize(StyleGuard.clock(source, beside: written).replacing(#/\b\w+ (?=(?:\w+ )?(?:things|points|reasons)\b)/#.ignoresCase(), with: ""))
        let numbers = SpokenNumbers.spelled(in: normal), tried = SpokenNumbers.takenBack(in: normal, among: locatedTokens(in: normal) + numbers, by: written)
        let normalCorrections = SpokenCorrection.takenBack(in: normal, by: written)
        let normalWritten = SpokenNumbers.normalize(written)
        lazy var bothWords = (said: SpokenCorrection.words(normal), written: SpokenCorrection.words(normalWritten))
        let values = Set(StyleGuard.numbers(in: written, beside: source) + (locatedTokens(in: normalWritten) + SpokenNumbers.spelled(in: normalWritten)).map { $0.value.filter(\.isNumber) })
        for number in numbers where number.value != "1" && !tried.contains(number.location) && !normalCorrections.contains(where: { SpokenCorrection.mayGo(number.location, in: $0, of: normal) { bothWords } }) {
            guard !values.contains(number.value.filter(\.isNumber)) else { continue }
            let following = spokenWords((normal as NSString).substring(from: number.location)).map(\.word)
            // "Twelve hundred years I mean it's been sixteen days"
            if let cue = following.prefix(7).indices.first(where: { following[$0...].starts(with: ["i", "mean"]) }),
               following.dropFirst(cue + 2).prefix(6).contains(where: { SpokenNumbers.isPart($0) || $0.contains(where: \.isNumber) }) { continue }
            changed.formUnion(following.prefix { SpokenNumbers.isPart($0) })
        }

        // A stretch in which every word that says something is gone.
        let known = Set(left.map { String($0.prefix(4)) })
        var run: [String] = []
        for word in spokenWords(withoutRepeats(source)).map(\.word) + [""] where word.isEmpty || SpokenCorrection.saysSomething(word) && !vague.contains(word) {
            if !word.isEmpty, !known.contains(String(word.prefix(4))) { run.append(word); continue }
            if run.count >= 4 { changed.formUnion(run) }
            run = []
        }

        // A sentence nobody said, such as an answer: at least four of its words say something, and none of them was heard.
        let spokenStarts = Set(before.map { String($0.prefix(4)) })
        for sentence in written.split(whereSeparator: { ".!?\n".contains($0) }) {
            let telling = spokenWords(String(sentence)).map(\.word).filter { SpokenCorrection.saysSomething($0) && $0.count > 3 }
            if telling.count >= 4, telling.allSatisfy({ !spokenStarts.contains(String($0.prefix(4))) && !heard.contains($0) }) { changed.formUnion(telling) }
        }

        // "What time does the library open?" may not become "The library opens at noon."
        if !written.contains("?") {
            for asked in source.matches(of: askedWords) where !left.contains(asked.output.1.lowercased()) && !isTakenBack(NSRange(asked.range, in: source).location) {
                changed.insert(asked.output.1.lowercased())
            }
        }
        return changed
    }

    /// The first word of a question, at the start of the text or of a sentence that ends with a question mark.
    nonisolated(unsafe) private static let askedWords = #/(?:^|[.!?\n]\s+)(?:(?:okay|ok|so|and|um|uh|hey|well|but)[,\s]+)*(what|when|where|who|why|how|which|do|does|did|is|are|can|could|will|would|should|have|has)(?=\s+(?:[^\s.!?]+\s+){2,}[^\s.!?]+\?)/#.ignoresCase()

    /// An abandoned start is mostly made of these: "I was going to say something about, well anyway".
    private static let vague: Set = ["something", "anything", "anyway", "going", "gonna", "about", "say", "said", "want", "wanted", "think", "guess", "thing", "things"]

    private static let shortDays: Set = ["mon", "tue", "tues", "wed", "weds", "thu", "thur", "thurs", "fri", "tmrw", "tmr", "jan", "feb", "apr", "aug", "sept", "oct", "nov", "dec"]
    private static let limitWords = try! NSRegularExpression(pattern: #"\b(?:nobody|no one|none|nothing|nowhere|only|unless|except)\b"#)

    private static func spokenWords(_ text: String) -> [(word: String, location: Int)] {
        text.matches(of: /[\p{L}\p{N}]+(?:'\p{L}+)*/).map { ($0.output.lowercased(), NSRange($0.range, in: text).location) }
    }
}
