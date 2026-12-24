import Foundation

/// Finds the sentences that a rewrite left alone, so the check only has to judge what really changed.
///
/// Rambling speech is hard to divide into parts, and one part read wrongly refuses everything around it, although most sentences of
/// a long dictation come back with the very same words. The same means the same: every word, sign, digit and comma. Only an "um"
/// between pauses, an "oh," at the start and a contraction that was opened make no difference. What lies between two of these
/// sentences is judged on its own, so something that moved past one of them is still seen.
struct StyleKept {
    /// What is left between the sentences that are the same, in order. A side without words is empty.
    let blocks: [(said: String, written: String)]
    let foundAny: Bool

    private struct Word {
        /// As it was written, with what stands directly against it: "$400", "-18", "40%", "3-7".
        let text: String
        let start: Int
        /// The first word of a sentence may have a capital there and none elsewhere.
        var mayBeCapital: Bool
        /// Where its sentence begins, with an "um" that is passed over.
        var opening: Int
        /// What stands before it: nothing, a comma, or the end of a sentence.
        var pause: Int
        /// An "um" stood here, so nobody can tell whether there was a pause.
        var isLoose = false
        /// The sentence before it was a question.
        var asked: Bool
        /// Its sentence says when something holds, so it matters where that sentence ends.
        var hasCondition = false
    }

    private static let openers: Set<String> = ["so", "oh", "okay", "ok", "well", "yeah", "anyway", "alright", "basically"]
    private static let conditions: Set<String> = ["if", "unless", "until", "till", "when", "whenever", "because", "while", "once", "except", "provided", "otherwise", "before", "after", "since", "although", "as"]
    /// After these a comma turns the meaning round: "no, refunds are possible".
    private static let denials: Set<String> = ["no", "not", "never", "don't", "doesn't", "didn't", "can't", "won't", "nothing", "nobody"]

    private static func opened(_ word: String) -> [String] {
        let lower = word.lowercased()
        if ["it's", "that's", "there's", "here's", "what's", "who's", "where's", "he's", "she's"].contains(lower) { return [String(lower.dropLast(2)), "is"] }
        guard lower != "u", lower != "let's", !lower.hasSuffix("'s"), !lower.hasSuffix("'d") else { return [word] }
        let parts = StyleGuard.Speech.opened(lower)
        return parts.count == 1 ? [word] : parts
    }

    private static func words(_ text: String) -> [Word] {
        let ns = text.replacingOccurrences(of: "[‘’]", with: "'", options: .regularExpression) as NSString
        var out: [Word] = [], pause = 2, opening = 0, asked = false, isLoose = false, isNew = true, sentence = 0
        func close() {
            let isConditional = out[sentence...].contains { conditions.contains($0.text.lowercased()) }
            for index in sentence..<out.count { out[index].hasCondition = isConditional }
            sentence = out.count
        }
        let pieces = piece.matches(in: ns as String, range: NSRange(location: 0, length: ns.length)).map(\.range)
        for (index, range) in pieces.enumerated() {
            let whole = ns.substring(with: range), last = index > 0 ? NSMaxRange(pieces[index - 1]) : 0
            let gap = ns.substring(with: NSRange(location: last, length: range.location - last))
            let startsLine = index == 0 || gap.contains("\n")
            if startsLine, index > 0 { if pause != 2 { close() }; pause = 2; isNew = true }
            if isNew { opening = range.location; isNew = false }
            // A bullet, or a dash between two words.
            if ["-", "–", "—"].contains(whole) { pause = max(pause, 1); continue }
            let word = whole.replacingOccurrences(of: #"[.,;:!?…]+(?=["”')\]]*$)"#, with: "", options: .regularExpression)
            let signs = whole.dropFirst(0).reversed().prefix { ".,;:!?…\"”')]".contains($0) }
            let next = index + 1 < pieces.count ? ns.substring(with: pieces[index + 1]) : nil
            let ends = signs.contains { ".!?…".contains($0) } && StylePatch.endsSentence(whole, before: next.map { Substring($0) })
            let after = ends ? 2 : signs.contains { ",;:".contains($0) } ? 1 : 0
            defer {
                if ends { close(); isNew = true }
                if signs.contains("?") { asked = true }
            }
            let isLineEnd = next == nil || ns.substring(with: NSRange(location: NSMaxRange(range), length: pieces[index + 1].location - NSMaxRange(range))).contains("\n")
            let isApart = (pause > 0) && (after > 0 || isLineEnd)
            if isApart, ["um", "uh", "erm"].contains(word) || pause == 2 && ["Um", "Uh", "Erm"].contains(word) {
                if pause < 2 { isLoose = !denials.contains(out.last?.text.lowercased() ?? "") }
                pause = max(pause, after)
                continue
            }
            if pause == 2, after == 1, openers.contains(word.lowercased()) { continue }
            for (place, part) in opened(word).enumerated() {
                out.append(Word(text: part, start: range.location, mayBeCapital: pause == 2 && place == 0, opening: pause == 2 ? opening : range.location,
                                pause: place == 0 ? pause : 0, isLoose: place == 0 && isLoose, asked: place == 0 && asked))
            }
            (pause, asked, isLoose) = (after, false, false)
        }
        if sentence < out.count { close() }
        // The end of the text, as a place that has something before it.
        out.append(Word(text: "", start: ns.length, mayBeCapital: false, opening: ns.length, pause: 2, asked: asked))
        return out
    }
    private static let piece = try! NSRegularExpression(pattern: #"\S+"#)

    private static func isSame(_ one: Word, _ other: Word) -> Bool {
        func small(_ text: String) -> String { text.prefix(1).lowercased() + text.dropFirst() }
        return one.text == other.text || (one.mayBeCapital || other.mayBeCapital) && small(one.text) == small(other.text)
    }

    init(said: String, written: String) {
        let one = Self.words(said), other = Self.words(written)
        /// Where the same sentences begin and end in each text.
        var same: [(said: Range<Int>, written: Range<Int>)] = []
        var from = 0, index = 0
        while index < other.count - 1 {
            guard other[index].pause == 2 else { index += 1; continue }
            /// How many words from here are the same, up to a place where a sentence ends in both.
            func count(_ start: Int) -> Int {
                var count = 0, whole = 0
                while start + count < one.count - 1, index + count < other.count - 1, Self.isSame(one[start + count], other[index + count]) {
                    count += 1
                    let (a, b) = (one[start + count], other[index + count])
                    if a.asked != b.asked { break }
                    if a.pause != b.pause, !((a.isLoose || b.isLoose) && a.pause < 2 && b.pause < 2) {
                        // "I'll be late, start without me" and "I'll be late. Start without me". With an "if" that may move what it holds for.
                        guard a.pause > 0, b.pause > 0, ![one[start + count - 1], a, other[index + count - 1], b].contains(where: \.hasCondition) else { break }
                    }
                    if a.pause == 2, b.pause == 2 { whole = count }
                }
                return whole
            }
            let best = (from..<max(from, one.count - 1)).filter { one[$0].pause == 2 }.map { (start: $0, count: count($0)) }.max { $0.count < $1.count }
            guard let best, best.count >= 3 else { index += 1; continue }
            same.append((best.start..<(best.start + best.count), index..<(index + best.count)))
            from = best.start + best.count
            index += best.count
        }
        func part(_ text: String, _ words: [Word], _ start: Int, _ end: Int) -> String {
            let begin = start == 0 ? 0 : words[start].opening
            let part = (text as NSString).substring(with: NSRange(location: begin, length: max(0, words[end].opening - begin))).trimmingCharacters(in: .whitespacesAndNewlines)
            return start == end || !part.contains(where: { $0.isLetter || $0.isNumber }) ? "" : part
        }
        var blocks: [(said: String, written: String)] = [], last = (said: 0, written: 0)
        for run in same + [(one.count - 1..<one.count - 1, other.count - 1..<other.count - 1)] {
            blocks.append((part(said, one, last.said, run.said.lowerBound), part(written, other, last.written, run.written.lowerBound)))
            last = (run.said.upperBound, run.written.upperBound)
        }
        self.blocks = blocks.filter { !$0.said.isEmpty || !$0.written.isEmpty }
        foundAny = !same.isEmpty
    }
}
