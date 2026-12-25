import Foundation

/// Puts the spoken words back where cleanup changed something it may not change, and keeps the rest of the cleanup.
extension TextPipeline {
    /// The cleaned text with what is in doubt as it was spoken, or nil when nothing could be put back. A number goes back with
    /// the words that cleanup left out behind it when both sides are ways to write the same one and nothing else was changed there.
    /// Otherwise the whole spoken sentence goes back, with everything that was left out around it, because "ten, no, let's say twelve"
    /// may not become "ten". The caller checks the result again.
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
        let gaps = gaps(said, cleaned), inSentences = IndexSet(sentences.flatMap(Array.init))
        /// Whether the speaker had finished a sentence before this word.
        func isStop(_ index: Int) -> Bool {
            index == 0 || index == said.count || source[said[index - 1].range].contains(/[.!?]["”)]?$/)
                || source[said[index - 1].range.upperBound..<said[index].range.lowerBound].contains("\n")
        }
        func isIn(_ gap: (said: Range<Int>, cleaned: Range<Int>), _ changed: Set<String>) -> Bool {
            !changed.isEmpty && (said[gap.said] + cleaned[gap.cleaned]).contains { word in
                word.key.split { !($0.isLetter || $0.isNumber || $0 == "'") }.contains { part in changed.contains { part == $0 || part.hasPrefix($0 + "'") } }
            }
        }
        /// The number with what cleanup left out behind it, so that "30 euros" for "$30" keeps its unit. Not what is said again right behind it,
        /// as in "five hundred for the, for the hall", or stands elsewhere now. Nil when that goes on in a sentence of its own, as in "Fifty. I mean euros."
        func phrase(_ number: ArraySlice<Word>, _ wrote: ArraySlice<Word>, in gap: (said: Range<Int>, cleaned: Range<Int>)) -> String? {
            var part = said[number.startIndex..<gap.said.upperBound]
            // "Fifty and" at the end of a sentence or line, or before a comma.
            if sentences.contains(where: { $0.upperBound == wrote.endIndex }) || written[cleaned[wrote.endIndex - 1].range].contains(/[.,;:!?]$/) {
                while part.endIndex > number.endIndex, let last = part.last, joining.contains(last.key) || last.key == "like" { part.removeLast() }
            }
            guard !part.indices.dropFirst().contains(where: isStop) else { return nil }
            let left = words(withoutFillers(text(part[number.endIndex...], of: source))).map(\.key).drop { joining.contains($0) && $0 != "or" }
            let behind = words(withoutFillers(text(said[part.endIndex...], of: source))).map(\.key)
            let elsewhere = (cleaned[..<gap.cleaned.lowerBound] + cleaned[gap.cleaned.upperBound...]).map(\.key)
            let isAgain = !isStop(part.endIndex) && behind.starts(with: left)
            let isElsewhere = left.contains { key in elsewhere.count { $0 == key } >= said.count { $0.key == key } }
            return withoutFillers(text(isAgain || isElsewhere ? number : part, of: source))
        }
        for gap in gaps {
            let before = text(said[gap.said], of: source), after = text(cleaned[gap.cleaned], of: written)
            // "3." in front of a list item is no number that was said.
            let here = values(before), now = values(gap.cleaned.filter(inSentences.contains).map { String(written[cleaned[$0].range]) }.joined(separator: " "))
            let isDoubt = doubts.contains { doubtCounts(before)[$0] != doubtCounts(after)[$0] }
                || swapsPeople(said[gap.said], cleaned[gap.cleaned]) || losesPerson(said, gap) || isIn(gap, meaning.filter { !SpokenNumbers.isPart($0) })
            guard isDoubt || now.contains(where: invented.contains) || here.contains(where: lost.contains) || isIn(gap, meaning) || isMoved && here != now else { continue }
            let number = numberPart(of: said[gap.said]), wrote = numberPart(of: cleaned[gap.cleaned])
            // Only when cleanup wrote nothing else there but a list marker. "30 euros" for "30 dollars" would become "30 dollars euros".
            if !isDoubt, !isMoved, wrote.count == gap.cleaned.count(where: inSentences.contains),
               let digits = digits(wrote.map(\.key)), digits == Self.digits(number.map(\.key)), let phrase = phrase(number, wrote, in: gap) {
                numbers.append((wrote.startIndex..<wrote.endIndex, phrase))
            } else {
                // A sentence that was moved away would come back beside its wrong version.
                let mine = carried(said[gap.said], withPeople: gap.cleaned.isEmpty)
                if gaps.contains(where: { $0.said != gap.said && !mine.isDisjoint(with: carried(cleaned[$0.cleaned]).subtracting(carried(said[$0.said]))) }) { return nil }
                // Words left out between two sentences belong to the one that the speaker had begun, or to both without a full stop there.
                let isInside = sentences.contains { $0.lowerBound < gap.cleaned.lowerBound && gap.cleaned.upperBound < $0.upperBound }
                let before = sentences.lastIndex { $0.upperBound <= gap.cleaned.lowerBound }, next = sentences.firstIndex { $0.lowerBound >= gap.cleaned.upperBound }
                let touched = sentences.indices.filter { sentences[$0].overlaps(gap.cleaned) || isInside && sentences[$0].contains(gap.cleaned.lowerBound) }
                touched.forEach { whole.insert($0) }
                let begins = touched.first.map { gap.cleaned.lowerBound <= sentences[$0].lowerBound } ?? true
                let ends = touched.last.map { gap.cleaned.upperBound >= sentences[$0].upperBound } ?? true
                if let before, begins, !isStop(gap.said.lowerBound) || touched.isEmpty && next == nil { whole.insert(before) }
                // "And I'm not sure, but call Ann": the sentence behind begins after "but".
                let isJoined = gap.said.count > 1 && ["and", "but", "so", "then", "or", "because"].contains(said[gap.said.upperBound - 1].key)
                if let next, ends, !isStop(gap.said.upperBound) && !isJoined || touched.isEmpty && (before == nil || isStop(gap.said.lowerBound)) { whole.insert(next) }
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
        var edits: [(range: Range<String.Index>, text: String)] = [], putBack: [Word] = []
        let staying = Set(sentences.indices.filter { !whole.contains($0) }.map { cleaned[sentences[$0]].map(\.key) })
        func isKept(_ part: Range<Int>, in words: Range<Int>) -> Bool { words.contains { partner[$0].map(part.contains) ?? false } }
        /// A sentence at the edge goes only when cleanup had none of it in these words and it says nothing.
        func maySkip(_ part: Range<Int>, in words: Range<Int>) -> Bool { !isKept(part, in: words) && said[part].allSatisfy { joining.contains($0.key) } }
        /// The spoken words of these sentences. When a neighbor was reworded where they meet, its own spoken words end at the full stop,
        /// and without one it goes back too, so that nothing is said twice. So does one whose end or beginning would stand alone here.
        func spokenPart(of run: Range<Int>) -> (part: Range<Int>, neighbor: Int?) {
            let words = sentences[run.lowerBound].lowerBound..<sentences[run.upperBound - 1].upperBound
            var start = (0..<words.lowerBound).reversed().lazy.compactMap { partner[$0] }.first.map { $0 + 1 } ?? 0
            var end = (words.upperBound..<cleaned.count).lazy.compactMap { partner[$0] }.first ?? said.count
            let shared = words.compactMap { partner[$0] }
            if run.lowerBound > 0, partner[sentences[run.lowerBound - 1].upperBound - 1] == nil, start < end {
                if let stop = (start + 1..<max(start + 1, (shared.first ?? end - 1) + 1)).first(where: isStop) { start = stop } else if !isStop(start) { return (start..<end, run.lowerBound - 1) }
            }
            if run.upperBound < sentences.count, partner[sentences[run.upperBound].lowerBound] == nil, start < end {
                let from = (shared.last ?? start) + 1
                if let stop = (from..<max(from, end)).last(where: isStop) { end = stop } else if !isStop(end) { return (start..<end, run.upperBound) }
            }
            var part = start..<max(start, end)
            if let stop = part.dropFirst().first(where: isStop), maySkip(part.lowerBound..<stop, in: words) { part = stop..<part.upperBound }
            if let stop = part.dropFirst().last(where: isStop), maySkip(stop..<part.upperBound, in: words) { part = part.lowerBound..<stop }
            if part.dropFirst().contains(where: isStop) {
                if !isStop(part.lowerBound), run.lowerBound > 0 { return (part, run.lowerBound - 1) }
                if !isStop(part.upperBound), run.upperBound < sentences.count { return (part, run.upperBound) }
            }
            return (part, nil)
        }
        while case let neighbors = whole.rangeView.compactMap({ spokenPart(of: $0).neighbor }), !neighbors.isEmpty { neighbors.forEach { whole.insert($0) } }
        for run in whole.rangeView {
            let words = sentences[run.lowerBound].lowerBound..<sentences[run.upperBound - 1].upperBound, part = spokenPart(of: run).part
            let line = written[..<cleaned[words.lowerBound].range.lowerBound].split(omittingEmptySubsequences: false) { $0 == "\n" }.last ?? ""
            // Several items of a list would become one.
            guard !part.isEmpty, !words.contains(where: { index in !run.contains { sentences[$0].contains(index) } }) else { return nil }
            guard let sentence = asSentence(text(said[part], of: source), insteadOf: text(cleaned[words], of: written), isNumbered: line.contains(/^\s*\d{1,2}[.)]\s*$/)) else { return nil }
            // Said twice, or moved by cleanup: "You will." would stand there twice, or be missing once.
            let stops = [part.lowerBound] + part.dropFirst().filter(isStop) + [part.upperBound]
            if zip(stops, stops.dropFirst()).contains(where: { staying.contains(said[$0..<$1].map(\.key)) && !isKept($0..<$1, in: words) }) { return nil }
            putBack += said[part]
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
        // Nothing that says something may be lost or doubled on the way.
        let spoken = telling(said[...]), kept = telling(cleaned[...]), now = telling(words(result)[...])
        func digitCounts(_ text: String) -> [String: Int] { Dictionary(values(text).map { ($0.filter(\.isNumber), 1) }, uniquingKeysWith: +) }
        let spokenDigits = digitCounts(source), keptDigits = digitCounts(written)
        guard telling(putBack[...]).keys.allSatisfy({ now[$0] != nil }), spoken.allSatisfy({ now[$0.key, default: 0] >= min($0.value, kept[$0.key, default: 0]) }),
              now.allSatisfy({ $0.value <= max(spoken[$0.key, default: 0], kept[$0.key, default: 0]) }),
              digitCounts(result).allSatisfy({ $0.value <= max(spokenDigits[$0.key, default: 0], keptDigits[$0.key, default: 0]) }) else { return nil }
        return result
    }

    private static let joining: Set = ["and", "so", "then", "okay", "ok", "oh", "or", "but", "because", "um", "umm", "uh", "uhh", "erm", "yeah", "well", "the", "a", "an", "my", "your", "",
                                       "first", "second", "third", "fourth", "fifth", "sixth"]

    /// How often each word that says something stands there.
    private static func telling(_ words: ArraySlice<Word>) -> [String: Int] {
        Dictionary(words.flatMap { $0.key.split { !($0.isLetter || $0.isNumber || $0 == "'") }.map(String.init) }
            .filter { SpokenCorrection.saysSomething($0) && !joining.contains($0) }.map { ($0, 1) }, uniquingKeysWith: +)
    }

    /// The words that show where a sentence went. When it was left out, who it is about counts too: "You can't" may have become "You and Lena can".
    private static func carried(_ words: ArraySlice<Word>, withPeople: Bool = true) -> Set<String> {
        Set(telling(words).keys).union(!withPeople ? [] : words.compactMap { $0.key.split(separator: "'").first.map(String.init) }
            .filter(["i", "you", "he", "she", "we", "they", "me", "him", "her", "us", "them"].contains))
    }

    private static func withoutFillers(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?i)\b(?:um+|uh+|erm)\b,?\s*"#, with: "", options: .regularExpression)
    }

    /// Spoken words between cleaned sentences: without "um" and doubled words, with a capital and an end. Nil when they say
    /// nothing by themselves.
    private static func asSentence(_ spoken: String, insteadOf written: String, isNumbered: Bool) -> String? {
        var spoken = saidOnce(withoutFillers(spoken)
            .replacingOccurrences(of: #"(?i),\s*(?:you know|like),"#, with: "", options: .regularExpression))
        if isNumbered {
            spoken = spoken.replacingOccurrences(of: #"(?i)^(?:and\s+)?(?:then\s+)?(?:first|second|third|fourth|fifth|sixth)(?:ly)?[,:]\s+"#, with: "", options: .regularExpression)
        }
        // What joined it to its neighbors goes, unless cleanup kept that word or the sentence needs it, as in "so far" and "because of".
        let keys = words(written).map(\.key)
        func joins(_ words: [String], _ isKept: (String) -> Bool) -> String { "(?:" + (words.filter { !isKept($0) } + ["(?!)"]).joined(separator: "|") + #")\b"# }
        let before = joins(["and", "but"]) { keys.first == $0 } + "|" + joins(["so", "then", "okay", "oh"], keys.contains) + #"(?=[,.]|\s+(?:i|we|you|he|she|it|they|the|and|so|then|okay)\b)"#
        let behind = joins(["and", "so", "then", "or", "but", "because"]) { keys.last == $0 }
        var text = spoken.replacingOccurrences(of: "(?i)^(?:(?:" + before + #")[,.]?\s*)+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)(?:[,\s]+"# + behind + #",?)+\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: ",;:- ").union(.newlines))
        // "And then the colors, the" belongs to what follows.
        text = text.replacingOccurrences(of: #"(?i)[,\s]+(?:the|a|an|my|your)$"#, with: "", options: .regularExpression)
        guard !text.isEmpty else { return nil }
        // It may end inside a closing quote or bracket. A question stays one when it still begins like the one that cleanup wrote.
        let closing = text.reversed().prefix { "\"”)]".contains($0) }, last = text.dropLast(closing.count).last ?? " "
        func bare(_ key: String) -> String { ["can't": "can", "won't": "will"][key] ?? key.replacingOccurrences(of: "n't", with: "") }
        let asked = words(text).prefix(2).map(\.key), first = asked.first ?? ""
        let isTold = ["what", "when", "where", "who", "why", "how"].contains(first) && ["i", "you", "we", "they", "he", "she", "it"].contains(asked.last)
        // "Can't you come" asks, "can't come today" does not.
        let isAsked = bare(first) == keys.first.map(bare) && !isTold && (!first.hasSuffix("n't") || asked.last == keys.dropFirst().first)
        if written.last == "?", closing.isEmpty ? !".!?".contains(last) : last != "?", isAsked {
            text += "?"
        } else if !".!?".contains(last) {
            text.insert(".", at: ["\"", "”"].contains(closing.first) ? text.index(before: text.endIndex) : text.endIndex)
        }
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
        let gaps = gaps(said, cleaned)
        // "Can you bring it" may not become "I can bring it", where a word stands between the two changes.
        let isSwapped = zip(gaps, gaps.dropFirst()).contains { one, two in
            two.said.lowerBound - one.said.upperBound <= 1 && one.said.count + one.cleaned.count + two.said.count + two.cleaned.count <= 4
                && swapsPeople(said[one.said.lowerBound..<two.said.upperBound], cleaned[one.cleaned.lowerBound..<two.cleaned.upperBound])
        }
        return isSwapped || gaps.contains { swapsPeople(said[$0.said], cleaned[$0.cleaned]) || losesPerson(said, $0) }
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
            .replacingOccurrences(of: SpokenCorrection.pattern, with: " ", options: .regularExpression)
            // The month.
            .replacingOccurrences(of: #"\bmay\b(?=,?\s+\d)|(?<=\b(?:in|of|by|until|till|since|last|next|early|late)\s)may\b"#, with: " ", options: .regularExpression)
        let group: Set = ["maybe", "perhaps", "possibly", "may", "might"]
        return Dictionary(matches(meaningWords, text).map { ($0 == "cannot" || $0.hasSuffix("n't") ? "not" : group.contains($0) ? "maybe" : $0, 1) }, uniquingKeysWith: +)
    }

    /// "The the" and "I think, I think" once. Numbers stay, and so do words that people double on purpose.
    private static func saidOnce(_ text: String) -> String {
        var text = text, from = text.startIndex
        let kept: Set = ["had", "that", "very", "really", "no", "never", "bye", "ha", "so"]
        while let match = text[from...].firstMatch(of: /(?i)\b([\w'’]+(?:\s+[\w'’]+){0,3})[\s,…–—-]+\1(?![\w'’])/) {
            let words = match.output.1.lowercased().split(separator: " ").map(String.init)
            // "I saw Omar, Omar didn't see me" is two clauses.
            let isTwo = match.output.0.contains(",") && SpokenCorrection.saysSomething(words.last ?? "")
            if isTwo || words.contains(where: { $0.contains(where: \.isNumber) || SpokenNumbers.isPart($0) }) || words.count == 1 && kept.contains(words[0]) {
                from = text.index(after: match.range.lowerBound)
            } else {
                let start = text.distance(from: text.startIndex, to: match.range.lowerBound)
                text.replaceSubrange(match.range, with: String(match.output.1))
                from = text.index(text.startIndex, offsetBy: start)
            }
        }
        return text
    }

    /// "We can't, um, we can't" and "I don't, I don't think" say it once. With `loosely`, so does "it wasn't, the light wasn't on".
    static func withoutRepeats(_ text: String, loosely: Bool = false) -> String {
        let loose = #"(?i)\b(\w+n't|not|no|never|maybe)\b(?:[,…–—-]+|\.{2,})\s+(?:[\w']+\s+){0,3}?\1\b"#
        // "I don't know, maybe" only says "maybe".
        return (loosely ? text.replacingOccurrences(of: loose, with: "$1", options: .regularExpression) : text)
            .replacingOccurrences(of: #"(?i)\bi don't know[,.]?\s+(?=(?:so\s+)?maybe\b)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\b(?!not[.!?])(\w+(?:'\w+)?(?:\s+\w+(?:'\w+)?){0,4})(?:[\s,.…–—-]+(?:(?:um+|uh+|er|like|you know|i mean)[\s,.…–—-]+)*\1\b)+"#,
                                  with: "$1", options: .regularExpression)
    }

    /// The words that say "no" or "maybe" which cleanup added, or lost. A repeat may go, and so may what a correction took back.
    static func changedDoubts(source: String, written: String) -> [String] {
        let source = plainQuotes(source), written = plainQuotes(written)
        let firm = doubtCounts(withoutRepeats(source)), after = doubtCounts(written)
        // "I can't, Omar can't" may be one thing or two. A word is added when either way of counting finds one more.
        let counts = [false, true].map { (doubtCounts(withoutRepeats(source, loosely: $0)), doubtCounts(withoutRepeats(written, loosely: $0))) }
        let takenBack = doubtCounts(SpokenCorrection.excused(meaningWords, in: source, by: written, withPhrase: false).joined(separator: "\n"))
        return Set(firm.keys).union(after.keys).filter { word in
            counts.contains { $0.1[word, default: 0] > $0.0[word, default: 0] } || firm[word, default: 0] - after[word, default: 0] > takenBack[word, default: 0]
        }.sorted()
    }
}
