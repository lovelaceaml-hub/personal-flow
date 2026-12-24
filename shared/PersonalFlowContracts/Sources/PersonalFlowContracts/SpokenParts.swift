import Foundation

/// Puts the spoken words back where cleanup changed something it may not change, and keeps the rest of the cleanup.
extension TextPipeline {
    /// The cleaned text with every doubtful number, "not" and "maybe" as it was spoken, or nil when nothing could be put back.
    /// The caller checks the result again, so a wrong number still never comes out.
    static func keepingSpokenParts(source: String, written: String) -> String? {
        let said = words(source), cleaned = words(written)
        let saidValues = values(source), cleanedValues = values(written)
        let normal = SpokenNumbers.normalize(source), reach = SpokenCorrection.reach(in: normal)
        let invented = Set(cleanedValues).subtracting(saidValues)
        let lost = Set(locatedTokens(in: normal).filter { !reach.contains($0.location) }.map(\.value)).subtracting(cleanedValues)
            .subtracting(SpokenNumbers.takenBack(in: normal))
        let isMoved = evaluateSemanticInvariant(rawDeterministic: source, polishedCandidate: written).reason == "reordered_numbers"
        let doubts = changedDoubts(source: source, written: written)

        func text(_ words: ArraySlice<Word>, of whole: String) -> String {
            guard let first = words.first, let last = words.last else { return "" }
            return String(whole[first.range.lowerBound..<last.range.upperBound])
        }
        var result = "", done = written.startIndex, hasChanged = false
        for gap in gaps(said, cleaned) {
            let before = text(said[gap.said], of: source), after = text(cleaned[gap.cleaned], of: written)
            let here = values(before), now = values(after)
            let isDoubt = doubts.contains { doubtCounts(before)[$0] != doubtCounts(after)[$0] }
            let isWrong = isDoubt || now.contains(where: invented.contains) || here.contains(where: lost.contains) || isMoved && here != now
            // Lines are layout, and a part that spans them has no one place to go back to.
            guard isWrong, !before.isEmpty || !after.isEmpty, !(before + after).contains("\n") else { continue }
            hasChanged = true
            let marks = CharacterSet(charactersIn: ".,;:!?")
            // Where only a number was written, only the number goes back, without a restart that was left out beside it.
            let isOnlyNumber = !isDoubt && !gap.cleaned.isEmpty && cleaned[gap.cleaned].allSatisfy(\.isNumber)
            var spoken = (isOnlyNumber ? text(numberPart(of: said[gap.said]), of: source) : before).replacingOccurrences(of: #"(?i)\b(?:um+|uh+|erm)\b,?\s*"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: marks.union(.whitespaces))
            let start = gap.cleaned.lowerBound < cleaned.count ? cleaned[gap.cleaned.lowerBound].range.lowerBound : written.endIndex
            let end = gap.cleaned.isEmpty ? start : cleaned[gap.cleaned.upperBound - 1].range.upperBound
            result += written[done..<start]
            done = end
            let beginsSentence = result.last { !$0.isWhitespace }.map { ".!?".contains($0) } ?? true
            if beginsSentence { spoken = spoken.prefix(1).uppercased() + spoken.dropFirst() }
            if gap.cleaned.isEmpty {
                result += start == written.endIndex ? " " + spoken : spoken + " "
                // "Send it" had a capital because it came first.
                if beginsSentence, start < written.endIndex, gap.said.upperBound < said.count, source[said[gap.said.upperBound].range.lowerBound].isLowercase {
                    result += written[start].lowercased()
                    done = written.index(after: start)
                }
            } else {
                if spoken.isEmpty, result.last == " " { result.removeLast() }
                result += spoken + String(after.reversed().prefix { $0.unicodeScalars.allSatisfy(marks.contains) }.reversed())
            }
        }
        return hasChanged ? result + written[done...] : nil
    }

    private struct Word {
        let key: String
        let range: Range<String.Index>
        /// Part of a number or its unit, so it is never split from the words beside it.
        var isNumber: Bool { key.contains(where: \.isNumber) || key.split(separator: "-").contains { SpokenNumbers.isPart(String($0)) } }
    }

    /// From the first number word to the last, with the "a" of "a hundred".
    private static func numberPart(of words: ArraySlice<Word>) -> ArraySlice<Word> {
        guard var first = words.firstIndex(where: \.isNumber), let last = words.lastIndex(where: \.isNumber) else { return words }
        if first > words.startIndex, words[first - 1].key == "a" { first -= 1 }
        return words[first...last]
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

    // MARK: - "Not" and "maybe"

    private static let doubtWords = try! NSRegularExpression(
        pattern: #"\b(?:not|never|no|cannot|\w+n't|without|maybe|perhaps|possibly|probably|might|may|uncertain|unsure)\b"#)

    /// `isFirm` leaves out a "no" that stands alone, as in "no, we can go", which cleanup may drop.
    private static func doubtCounts(_ text: String, isFirm: Bool = false) -> [String: Int] {
        // "No wait" and "no, sorry" correct something. They deny nothing.
        let text = text.lowercased().replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: SpokenCorrection.pattern + #"|\bno,?\s+(?:sorry|actually|make|i mean)\b"#, with: " ", options: .regularExpression)
        let ns = text as NSString
        var counts: [String: Int] = [:]
        for match in doubtWords.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let word = ns.substring(with: match.range)
            if isFirm, word == "no", ns.substring(from: NSMaxRange(match.range)).first.map({ !$0.isWhitespace }) ?? true { continue }
            counts[word == "cannot" || word.hasSuffix("n't") ? "not" : word, default: 0] += 1
        }
        return counts
    }

    /// "We can't, um, we can't" says it once.
    private static func withoutRepeats(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?i)\b(\w+(?:['’]\w+)?(?:\s+\w+(?:['’]\w+)?){0,4})(?:[\s,.…–—-]+(?:(?:um+|uh+|er|like|i mean|you know)\b[\s,.…]*)*\1\b)+"#,
                                  with: "$1", options: .regularExpression)
    }

    /// The words that say "no" or "maybe" which cleanup added, or lost. A repeat may go, and so may what a correction took back.
    static func changedDoubts(source: String, written: String) -> [String] {
        let before = doubtCounts(source), firm = doubtCounts(withoutRepeats(source), isFirm: true), after = doubtCounts(written)
        let takenBack = doubtCounts(SpokenCorrection.reach(in: source).rangeView.map { (source as NSString).substring(with: NSRange($0)) }.joined(separator: "\n"))
        return Set(before.keys).union(after.keys).filter {
            after[$0, default: 0] > before[$0, default: 0] || firm[$0, default: 0] - after[$0, default: 0] > takenBack[$0, default: 0]
        }.sorted()
    }
}
