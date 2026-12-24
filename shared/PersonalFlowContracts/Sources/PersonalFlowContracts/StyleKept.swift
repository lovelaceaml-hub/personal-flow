import Foundation

/// Takes out the sentences that a rewrite left alone, so the check only has to judge what really changed.
///
/// Rambling speech is hard to divide into parts, and one part read wrongly refuses everything around it, although most
/// sentences of a long dictation come back with the very same words. Those need no reading: whatever they mean, they
/// still mean it. What is left over on either side is complete sentences, and gets the whole check.
struct StyleKept {
    /// What is left of each text. Both are empty when no sentence changed.
    let said: String, written: String
    /// Whether anything was the same.
    let foundAny: Bool

    private struct Word {
        let text: String
        let range: NSRange
        /// Where its sentence begins, with an "oh" or "please" that is passed over.
        var opening: Int
        /// What stands before it: nothing, a comma or an "and", or the end of a sentence.
        var pause: Int
        /// The sentence before it was a question.
        var asked: Bool
    }

    private static let sounds: Set<String> = ["um", "uh", "er", "erm", "hmm", "mm", "please", "and", "also", "the"]
    /// These say nothing at the start of a sentence, or between commas.
    private static let openers: Set<String> = ["so", "oh", "okay", "ok", "well", "yeah", "also", "anyway", "alright", "like", "basically", "actually", "now"]
    private static let isShort: Set<String> = ["it", "that", "there", "here", "what", "who", "where", "he", "she", "how", "this"]

    private static func words(_ text: String) -> [Word] {
        let text = text.replacingOccurrences(of: "[‘’]", with: "'", options: .regularExpression), ns = text as NSString
        var out: [Word] = [], last = "", end = 0, pause = 2, asked = false, opening = 0
        let matches = StyleGuard.Speech.word.matches(in: text, range: NSRange(location: 0, length: ns.length))
        for (index, match) in matches.enumerated() {
            // The dot in "Mrs. Lane" ends nothing.
            func mark(_ gap: String, after last: String) -> Int { StylePatch.isShortened(last + gap.prefix(1)) ? 0 : mark(gap) }
            func mark(_ gap: String) -> Int { gap.contains { ".!?\n".contains($0) } ? 2 : gap.contains { ",;:–—()\"“”•".contains($0) } || gap.contains(" - ") ? 1 : 0 }
            let gap = ns.substring(with: NSRange(location: end, length: match.range.location - end))
            let pauseHere = mark(gap, after: last)
            if pauseHere == 2 || index == 0 { opening = match.range.location }
            pause = max(pause, pauseHere)
            last = ns.substring(with: match.range)
            asked = asked || gap.contains("?")
            end = NSMaxRange(match.range)
            let next = index + 1 < matches.count ? mark(ns.substring(with: NSRange(location: end, length: matches[index + 1].range.location - end)), after: last) : 2
            let word = ns.substring(with: match.range).lowercased()
            // What is passed over still separates what is around it.
            if sounds.contains(word) { pause = max(pause, word == "and" ? 1 : 0); continue }
            if openers.contains(word), pause == 2 || pause == 1 && next > 0 || word == "like" && next == 1 { continue }
            if word == "a" || word == "an", index + 1 < matches.count, !["few", "little", "lot", "bit", "couple"].contains(ns.substring(with: matches[index + 1].range).lowercased()) { continue }
            if word == "got", let last = out.last?.text, ["have", "has"].contains(last), pause == 0 { continue }
            var parts = StyleGuard.Speech.opened(word)
            if word.hasSuffix("'s") { parts.append(isShort.contains(parts[0]) ? "is" : "'s") }
            for (place, part) in parts.enumerated() {
                out.append(Word(text: part, range: match.range, opening: pause == 2 ? opening : match.range.location, pause: place == 0 ? pause : 0, asked: place == 0 && asked))
            }
            (pause, asked) = (0, false)
        }
        // The end of the text, as a place that has something before it.
        let rest = ns.substring(from: end)
        out.append(Word(text: "", range: NSRange(location: ns.length, length: 0), opening: ns.length, pause: 2, asked: asked || rest.contains("?")))
        return withoutStutters(out)
    }

    /// "I was thinking, I was thinking we should" is said once.
    private static func withoutStutters(_ words: [Word]) -> [Word] {
        var out: [Word] = []
        for word in words {
            out.append(word)
            for length in 1...5 where out.count >= length * 2 {
                let last = out.suffix(length), before = out.dropLast(length).suffix(length)
                guard last.map(\.text) == before.map(\.text), last.first!.pause < 2, !last.contains(where: \.asked) else { continue }
                out.removeLast(length)
                break
            }
        }
        return out
    }

    init(said: String, written: String) {
        let one = Self.words(said), other = Self.words(written)
        var gone: (said: [NSRange], written: [NSRange]) = ([], [])
        var from = 0, index = 0
        while index < other.count - 1 {
            guard other[index].pause == 2 else { index += 1; continue }
            /// How many words from here are the same, up to a place where a sentence ends in both.
            func same(_ start: Int) -> Int {
                var count = 0, whole = 0
                while start + count < one.count - 1, index + count < other.count - 1, one[start + count].text == other[index + count].text {
                    count += 1
                    let (a, b) = (one[start + count], other[index + count])
                    if a.asked != b.asked { break }
                    // Where a sentence ends in one, the other has at least a comma: "I'm not going. If it rains, we stay" is
                    // not "I'm not going if it rains. We stay".
                    if a.pause == 2 && b.pause == 0 || b.pause == 2 && a.pause == 0 { break }
                    if a.pause == 2, b.pause == 2 { whole = count }
                }
                return whole
            }
            let best = (from..<max(from, one.count - 1)).filter { one[$0].pause == 2 }.map { (start: $0, count: same($0)) }.max { $0.count < $1.count }
            guard let best, best.count >= 3 else { index += 1; continue }
            func range(_ words: [Word], _ start: Int, _ text: String) -> NSRange {
                let begin = start == 0 ? 0 : words[start].opening
                return NSRange(location: begin, length: words[start + best.count].opening - begin)
            }
            gone.said.append(range(one, best.start, said))
            gone.written.append(range(other, index, written))
            from = best.start + best.count
            index += best.count
        }
        func rest(_ text: String, _ ranges: [NSRange]) -> String {
            let out = NSMutableString(string: text)
            for range in ranges.reversed() { out.replaceCharacters(in: range, with: "") }
            return (out as String).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        (self.said, self.written, foundAny) = (rest(said, gone.said), rest(written, gone.written), !gone.said.isEmpty)
    }
}
