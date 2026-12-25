import Foundation

/// Puts the spoken words back where cleanup changed something it may not change, and keeps the rest of the cleanup.
extension TextPipeline {
    /// The cleaned text with what is in doubt as it was spoken, or nil when nothing could be put back. A number goes back alone
    /// when both sides are ways to write the same one. Otherwise the whole spoken sentence goes back, with everything that was
    /// left out around it, because "ten, no, let's say twelve" may not become "ten". The caller checks the result again.
    static func keepingSpokenParts(source: String, written: String, vocab: [VocabEntry] = []) -> String? {
        let said = words(source), cleaned = words(written)
        guard !said.isEmpty, !cleaned.isEmpty else { return nil }
        let cleanedValues = values(written)
        let normal = SpokenNumbers.normalize(source), numbered = locatedTokens(in: normal)
        let corrections = SpokenCorrection.takenBack(in: normal, by: written).filter(\.isSure)
        let takenBack = SpokenNumbers.takenBack(in: normal, among: numbered + SpokenNumbers.spelled(in: normal), by: written)
        let invented = Set(cleanedValues).subtracting(values(source)).subtracting(values(StyleGuard.clock(source, beside: written)))
        let lost = Set(numbered.filter { number in
            !takenBack.contains(number.location) && !corrections.contains { NSLocationInRange(number.location, $0.range) }
        }.map(\.value)).subtracting(cleanedValues)
        let isMoved = evaluateSemanticInvariant(rawDeterministic: source, polishedCandidate: written).reason == "reordered_numbers"
        let doubts = changedDoubts(source: source, written: written), meaning = changedMeaning(source: source, written: written, vocab: vocab)
        let sentences = sentences(of: cleaned, in: written)

        func text(_ words: ArraySlice<Word>, of whole: String) -> String {
            guard let first = words.first, let last = words.last else { return "" }
            return String(whole[first.range.lowerBound..<last.range.upperBound])
        }
        /// What to write instead of which words, and the sentences that go back as a whole.
        var numbers: [(cleaned: Range<Int>, spoken: String)] = [], whole = IndexSet()
        let gaps = gaps(said, cleaned)
        func isIn(_ gap: (said: Range<Int>, cleaned: Range<Int>), _ changed: Set<String>) -> Bool {
            !changed.isEmpty && (said[gap.said] + cleaned[gap.cleaned]).contains { word in
                word.key.split { !($0.isLetter || $0.isNumber || $0 == "'") }.contains { part in changed.contains { part == $0 || part.hasPrefix($0 + "'") } }
            }
        }
        for gap in gaps {
            let before = text(said[gap.said], of: source), after = text(cleaned[gap.cleaned], of: written)
            let here = values(before), now = values(after)
            let isDoubt = doubts.contains { doubtCounts(before)[$0] != doubtCounts(after)[$0] }
                || swapsPeople(said[gap.said], cleaned[gap.cleaned]) || losesPerson(said, gap) || isIn(gap, meaning.filter { !SpokenNumbers.isPart($0) })
            guard isDoubt || now.contains(where: invented.contains) || here.contains(where: lost.contains) || isIn(gap, meaning) || isMoved && here != now else { continue }
            let number = numberPart(of: said[gap.said]), wrote = numberPart(of: cleaned[gap.cleaned])
            if !isDoubt, !isMoved, !number.isEmpty, !wrote.isEmpty,
               let digits = digits(wrote.map(\.key)), digits == Self.digits(number.map(\.key)) {
                numbers.append((wrote.startIndex..<wrote.endIndex, text(number, of: source)))
            } else {
                // The words left out at the end of a sentence belong to it, and those at the very start to the first.
                let first = max(0, gap.cleaned.isEmpty && gap.cleaned.lowerBound > 0 ? gap.cleaned.lowerBound - 1 : gap.cleaned.lowerBound)
                let last = max(first, gap.cleaned.upperBound - 1)
                for (index, sentence) in sentences.enumerated() where sentence.overlaps(first..<(last + 1)) { whole.insert(index) }
            }
        }
        guard !whole.isEmpty || !numbers.isEmpty else { return nil }

        /// The spoken word that stands beside a cleaned one, for those that both have.
        var partner: [Int: Int] = [:], one = 0, other = 0
        for gap in gaps + [(said.count..<said.count, cleaned.count..<cleaned.count)] {
            while one < gap.said.lowerBound, other < gap.cleaned.lowerBound { partner[other] = one; one += 1; other += 1 }
            // A number beside a change is in the gap, also when it is the same on both sides.
            while one < gap.said.upperBound, other < gap.cleaned.upperBound, said[one].key == cleaned[other].key { partner[other] = one; one += 1; other += 1 }
            (one, other) = (gap.said.upperBound, gap.cleaned.upperBound)
        }
        var edits: [(range: Range<String.Index>, text: String)] = []
        for run in whole.rangeView {
            let words = sentences[run.lowerBound].lowerBound..<sentences[run.upperBound - 1].upperBound
            let start = (0..<words.lowerBound).reversed().lazy.compactMap { partner[$0] }.first.map { $0 + 1 } ?? 0
            let end = (words.upperBound..<cleaned.count).lazy.compactMap { partner[$0] }.first ?? said.count
            let line = written[..<cleaned[words.lowerBound].range.lowerBound].split(omittingEmptySubsequences: false) { $0 == "\n" }.last ?? ""
            guard start < end, let sentence = asSentence(text(said[start..<end], of: source), isNumbered: line.contains(/^\s*\d{1,2}[.)]\s*$/)) else { return nil }
            edits.append((cleaned[words.lowerBound].range.lowerBound..<cleaned[words.upperBound - 1].range.upperBound, sentence))
        }
        for number in numbers where !whole.contains(where: { sentences[$0].overlaps(number.cleaned) }) {
            let marks = String(written[cleaned[number.cleaned.upperBound - 1].range].reversed().prefix { ".,;:!?".contains($0) }.reversed())
            let first = cleaned[number.cleaned.lowerBound].range.lowerBound
            let spoken = number.spoken.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!? "))
            let begins = sentences.contains { $0.lowerBound == number.cleaned.lowerBound }
            edits.append((first..<cleaned[number.cleaned.upperBound - 1].range.upperBound, (begins ? spoken.prefix(1).uppercased() + spoken.dropFirst() : spoken) + marks))
        }
        var result = written
        for edit in edits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) { result.replaceSubrange(edit.range, with: edit.text) }
        return result
    }

    /// Spoken words between cleaned sentences: without "um" and doubled words, with a capital and an end. Nil when they say
    /// nothing by themselves.
    private static func asSentence(_ spoken: String, isNumbered: Bool) -> String? {
        var spoken = saidOnce(spoken.replacingOccurrences(of: #"(?i)\b(?:um+|uh+|erm)\b,?\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i),\s*(?:you know|like),"#, with: "", options: .regularExpression))
        // The last words of the sentence before and the first of the next one stay with those.
        func isTorn(_ part: Substring) -> Bool {
            part.split(separator: " ").count <= 3 && values(String(part)).isEmpty && doubtCounts(String(part)).isEmpty
        }
        if let first = spoken.firstMatch(of: /[.!?]\s+/), first.range.upperBound < spoken.endIndex, isTorn(spoken[..<first.range.lowerBound]) {
            spoken = String(spoken[first.range.upperBound...])
        }
        if let last = spoken.matches(of: /[.!?]\s+/).last, last.range.upperBound < spoken.endIndex, isTorn(spoken[last.range.upperBound...]) {
            spoken = String(spoken[...last.range.lowerBound])
        }
        if isNumbered {
            spoken = spoken.replacingOccurrences(of: #"(?i)^(?:and\s+)?(?:then\s+)?(?:first|second|third|fourth|fifth|sixth)(?:ly)?[,:]\s+"#, with: "", options: .regularExpression)
        }
        let joining = #"(?:and|so|then|okay|oh|or|but|because)\b"#
        var text = spoken.replacingOccurrences(of: "(?i)^(?:" + joining + #"[,.]?\s*)+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)(?:[,\s]+"# + joining + #"[,.]?)+\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: ",;:- ").union(.newlines))
        // "And then the colors, the" belongs to what follows.
        text = text.replacingOccurrences(of: #"(?i)[,\s]+(?:the|a|an|my|your)$"#, with: "", options: .regularExpression)
        guard !text.isEmpty else { return nil }
        if text.last.map({ !".!?".contains($0) }) ?? false { text += "." }
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// The sentences and lines of the cleaned text, as ranges of its words. A list marker belongs to none.
    private static func sentences(of words: [Word], in text: String) -> [Range<Int>] {
        var found: [Range<Int>] = [], start = 0
        func close(at end: Int) {
            while start < end, text[words[start].range].wholeMatch(of: /[-•]|\d{1,2}[.)]|\[[ x]?\]?|\]/) != nil { start += 1 }
            if start < end { found.append(start..<end) }
            start = end
        }
        for index in words.indices {
            let next = index + 1 < words.count ? words[index + 1].range.lowerBound : text.endIndex
            let isLineEnd = text[words[index].range.upperBound..<next].contains("\n")
            let isMarker = start == index && text[words[index].range].contains(/^\d{1,2}[.)]$/)
            if isLineEnd || !isMarker && text[words[index].range].contains(/[.!?]["”)]?$/) { close(at: index + 1) }
        }
        close(at: words.count)
        return found
    }

    private struct Word {
        let key: String
        let range: Range<String.Index>
        /// Part of a number or its unit, so it is never split from the words beside it.
        var isNumber: Bool { key.contains(where: \.isNumber) || key.split(separator: "-").contains { SpokenNumbers.isPart(String($0)) } }
    }

    /// From the first number word to the last, with the "a" of "a hundred".
    private static func numberPart(of words: ArraySlice<Word>) -> ArraySlice<Word> {
        guard var first = words.firstIndex(where: \.isNumber), let last = words.lastIndex(where: \.isNumber) else { return [] }
        if first > words.startIndex, words[first - 1].key == "a" { first -= 1 }
        return words[first...last]
    }

    /// The digits of one number, however it is written: "twelve four hundred" and "12,400" are 12400, "one fifty" and "$150" are 150.
    /// Nil when the words are not all part of one, so that "ten or fifteen" is none.
    private static func digits(_ words: [String]) -> String? {
        var out = "", run: [String] = []
        func close() -> Bool {
            guard !run.isEmpty else { return true }
            defer { run = [] }
            // The longest parts that are numbers by themselves, one behind the other.
            var rest = run[...]
            while !rest.isEmpty {
                guard let size = (1...rest.count).reversed().first(where: { SpokenNumbers.whole(Array(rest.prefix($0))) != nil }),
                      let value = SpokenNumbers.whole(Array(rest.prefix(size))) else { return false }
                out += String(value)
                rest = rest.dropFirst(size)
            }
            return true
        }
        for word in words.flatMap({ $0.split(separator: "-").map(String.init) }) {
            if word.contains(where: \.isNumber) {
                guard close(), out.isEmpty else { return nil }
                out = word.filter(\.isNumber)
            } else if ["dollars", "dollar", "bucks", "am", "pm"].contains(word) || word == "and" && run.isEmpty == false { continue } else { run.append(word) }
        }
        return close() && !out.isEmpty ? out : nil
    }

    private static func words(_ text: String) -> [Word] {
        text.matches(of: /\S+/).map { match in
            let key = match.output.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "$%-")).inverted)
            return Word(key: key.replacingOccurrences(of: "’", with: "'"), range: match.range)
        }
    }

    private static func values(_ text: String) -> [String] {
        let text = SpokenNumbers.normalize(text)
        return (locatedTokens(in: text) + SpokenNumbers.spelled(in: text)).sorted { $0.location < $1.location }.map(\.value)
    }

    /// The parts that differ, from first to last. A number beside one belongs to it.
    private static func gaps(_ said: [Word], _ cleaned: [Word]) -> [(said: Range<Int>, cleaned: Range<Int>)] {
        let change = cleaned.map(\.key).difference(from: said.map(\.key))
        var removed = Set<Int>(), added = Set<Int>()
        for step in change {
            switch step {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): added.insert(offset)
            }
        }
        var gaps: [(said: Range<Int>, cleaned: Range<Int>)] = []
        var one = 0, other = 0
        while one < said.count || other < cleaned.count {
            let start = (one, other)
            while removed.contains(one) { one += 1 }
            while added.contains(other) { other += 1 }
            guard (one, other) != start else { one += 1; other += 1; continue }
            var from = start
            while from.0 > 0, from.1 > 0, said[from.0 - 1].isNumber, from.0 - 1 >= gaps.last?.said.upperBound ?? 0 { from = (from.0 - 1, from.1 - 1) }
            // Equal words follow, and those that are numbers belong here, also when another change comes right behind them.
            while one < said.count, other < cleaned.count, !removed.contains(one), !added.contains(other), said[one].isNumber {
                one += 1; other += 1
                while removed.contains(one) { one += 1 }
                while added.contains(other) { other += 1 }
            }
            gaps.append((from.0..<one, from.1..<other))
        }
        return gaps
    }

    // MARK: - "I" and "you"

    /// "Ask me what I think" may not become "what do you think".
    static func swapsPeople(source: String, written: String) -> Bool {
        let said = words(source), cleaned = words(written)
        return gaps(said, cleaned).contains { swapsPeople(said[$0.said], cleaned[$0.cleaned]) || losesPerson(said, $0) }
    }

    /// "I need you to call" may not become "I need to call".
    private static func losesPerson(_ said: [Word], _ gap: (said: Range<Int>, cleaned: Range<Int>)) -> Bool {
        guard gap.cleaned.isEmpty, gap.said.count == 1, gap.said.lowerBound > 0, gap.said.upperBound < said.count else { return false }
        return ["you", "me", "him", "her", "them", "us"].contains(said[gap.said.lowerBound].key) && said[gap.said.upperBound].key == "to"
            && ["need", "needs", "needed", "want", "wants", "wanted", "like", "ask", "asked"].contains(said[gap.said.lowerBound - 1].key)
    }

    private static func swapsPeople(_ said: ArraySlice<Word>, _ cleaned: ArraySlice<Word>) -> Bool {
        func count(_ words: ArraySlice<Word>, _ people: Set<String>) -> Int {
            words.count { people.contains($0.key.replacingOccurrences(of: "’", with: "'").split(separator: "'").first.map(String.init) ?? "") }
        }
        let me: Set = ["i", "me", "my", "mine", "myself"], you: Set = ["you", "your", "yours", "yourself"]
        let mine = count(cleaned, me) - count(said, me), yours = count(cleaned, you) - count(said, you)
        return mine < 0 && yours > 0 || mine > 0 && yours < 0
    }

    // MARK: - "Not" and "maybe"

    private static func doubtCounts(_ text: String) -> [String: Int] {
        // "No wait" and "no, sorry" correct something. They deny nothing.
        let text = plainQuotes(text.lowercased())
            .replacingOccurrences(of: SpokenCorrection.pattern + #"|\bno,?\s+(?:sorry|actually|make|i mean)\b"#, with: " ", options: .regularExpression)
            // The month.
            .replacingOccurrences(of: #"\bmay\b(?=,?\s+\d)|(?<=\b(?:in|of|by|until|till|since|last|next|this|early|late)\s)may\b"#, with: " ", options: .regularExpression)
        let group: Set = ["maybe", "perhaps", "possibly", "may", "might"]
        return Dictionary(matches(meaningWords, text).map { ($0 == "cannot" || $0.hasSuffix("n't") ? "not" : group.contains($0) ? "maybe" : $0, 1) }, uniquingKeysWith: +)
    }

    /// "The the" and "I think, I think" once. Numbers stay, and so do words that people double on purpose.
    private static func saidOnce(_ text: String) -> String {
        var text = text, from = text.startIndex
        let kept: Set = ["had", "that", "very", "really", "no", "never", "bye", "ha", "so"]
        while let match = text[from...].firstMatch(of: /(?i)\b([\w'’]+(?:\s+[\w'’]+){0,3})[\s,…–—-]+\1(?![\w'’])/) {
            let words = match.output.1.lowercased().split(separator: " ").map(String.init)
            if words.contains(where: { $0.contains(where: \.isNumber) || SpokenNumbers.isPart($0) }) || words.count == 1 && kept.contains(words[0]) {
                from = text.index(after: match.range.lowerBound)
            } else {
                let start = text.distance(from: text.startIndex, to: match.range.lowerBound)
                text.replaceSubrange(match.range, with: String(match.output.1))
                from = text.index(text.startIndex, offsetBy: start)
            }
        }
        return text
    }

    /// "We can't, um, we can't" and "I don't, I don't think" say it once.
    static func withoutRepeats(_ text: String) -> String {
        // "It wasn't, the light wasn't on" breaks off and starts again, and "I don't know, maybe" only says "maybe".
        text.replacingOccurrences(of: #"(?i)\b(\w+n't|not|no|never|maybe)\b(?:[,…–—-]+|\.{2,})\s+(?:[\w']+\s+){0,3}?\1\b"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\bi don't know[,.]?\s+(?=(?:so\s+)?maybe\b)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\b(?!not[.!?])(\w+(?:'\w+)?(?:\s+\w+(?:'\w+)?){0,4})(?:[\s,.…–—-]+(?:(?:um+|uh+|er|like|you know|i mean)[\s,.…–—-]+)*\1\b)+"#,
                                  with: "$1", options: .regularExpression)
    }

    /// The words that say "no" or "maybe" which cleanup added, or lost. A repeat may go, and so may what a correction took back.
    static func changedDoubts(source: String, written: String) -> [String] {
        let source = plainQuotes(source), written = plainQuotes(written), ns = source as NSString
        let before = doubtCounts(source), firm = doubtCounts(withoutRepeats(source))
        let after = doubtCounts(written), once = doubtCounts(withoutRepeats(written))
        let phrases = SpokenCorrection.takenBack(in: source, by: written).map { ns.substring(with: $0.cue) }
        let takenBack = doubtCounts((phrases + SpokenCorrection.excused(meaningWords, in: source, by: written, withPhrase: false)).joined(separator: "\n"))
        // "No what I mean?" is "Know what I mean?"
        func knows(_ text: String) -> Int { text.lowercased().split { !($0.isLetter || $0 == "'") }.count { $0 == "know" } }
        let known = knows(written) - knows(source)
        return Set(before.keys).union(after.keys).filter {
            if $0 == "no", known != 0, once[$0, default: 0] - before[$0, default: 0] == -known { return false }
            return once[$0, default: 0] > before[$0, default: 0] || firm[$0, default: 0] - after[$0, default: 0] > takenBack[$0, default: 0]
        }.sorted()
    }
}
