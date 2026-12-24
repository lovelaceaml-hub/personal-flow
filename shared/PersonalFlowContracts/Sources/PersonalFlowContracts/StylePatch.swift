import Foundation

/// A rewrite in which each sentence was judged on its own, and what could not be vouched for is what was spoken.
///
/// One unclear sentence would otherwise throw away a whole long dictation. Every written sentence is paired with the spoken ones
/// it came from, and each pair gets the full check. Where a pair fails, the spoken sentences take its place, so nothing
/// that was not checked is ever used and nothing that was said gets lost, also when two sentences were paired wrongly.
enum StylePatch {
    struct Result: Equatable {
        let text: String
        /// How many spoken sentences took the place of rewritten ones.
        let kept: Int

        var notice: String? { kept == 0 ? nil : kept == 1 ? "One sentence stayed as you said it." : "\(kept) sentences stayed as you said them." }
    }

    /// With more of the spoken words than this kept, the style did too little to say that it was used. Below it, a text that is
    /// partly rewritten serves better than one with every "um" still in it.
    static let mostKept = 0.75
    /// Longer texts are judged as a whole.
    private static let mostSentences = 80

    struct Sentence {
        let text: String
        /// What stands before it: spaces, line breaks and a bullet.
        let lead: String
        var isBullet: Bool { lead.hasSuffix("- ") }
        var isHeading: Bool { ["Background:", "Limits:"].contains(text) }
    }

    /// "Mrs. Lane" and "J. Lane" go on after the dot.
    static func isShortened(_ text: String) -> Bool {
        text.range(of: #"(?:^|[^\p{L}])(?:[Mm]rs?|[Mm]s|[Dd]r|[Ss]t|[Pp]rof|vs|approx|e\.g|i\.e|(?-i:[A-HJ-Z]))\.$"#, options: .regularExpression) != nil
    }

    static func sentences(_ text: String) -> [Sentence] {
        var out: [Sentence] = [], lead = "", now = ""
        func close() {
            guard !now.isEmpty else { return }
            out.append(Sentence(text: now, lead: lead))
            (lead, now) = ("", "")
        }
        var rest = Substring(text)
        while let sign = rest.first {
            if now.isEmpty {
                let gap = rest.prefix(while: \.isWhitespace)
                if !gap.isEmpty { lead += gap; rest = rest.dropFirst(gap.count); continue }
                if rest.hasPrefix("- "), lead.isEmpty && out.isEmpty || lead.contains("\n") { lead += "- "; rest = rest.dropFirst(2); continue }
            }
            rest = rest.dropFirst()
            if sign == "\n" { close(); lead += "\n"; continue }
            now.append(sign)
            guard ".!?".contains(sign) || "\"”)".contains(sign) && now.dropLast().last.map({ ".!?".contains($0) }) == true,
                  rest.first.map({ $0.isWhitespace }) ?? true, !isShortened(now) || rest.isEmpty else { continue }
            close()
        }
        close()
        return out
    }

    /// The rewrite with spoken sentences where it could not be vouched for, or nil when too much would be left as it was said.
    static func patched(
        source: String, written: String, freedom: StyleFreedom, vocabulary: [VocabEntry] = [], cuts: Bool = false
    ) -> Result? {
        guard freedom == .reword || freedom == .reshape else { return nil }
        guard SelfCorrection.resolve(written).slips.isEmpty else { return nil }
        let spoken = sentences(source).filter { !words($0.text).isEmpty }, wrote = sentences(written)
        // A list or another layout that was dictated is kept or refused as a whole.
        guard spoken.allSatisfy({ !$0.lead.contains("\n") }) else { return nil }
        /// Parts of the spoken text and the number of the sentence each one is from.
        var said: [(text: String, of: Int)] = []
        for (index, sentence) in spoken.enumerated() {
            // "Send it to Carla. I mean Denise." is one thing, whatever the second half means.
            if let last = said.last, sentence.text.contains(corrects) {
                let whole = said.filter { $0.of == last.of }.map(\.text).joined(separator: " ") + " " + sentence.text
                said.removeAll { $0.of == last.of }
                said.append((whole, last.of))
                continue
            }
            // One with a correction in it is judged and kept whole, in the words that were spoken, so a correction that was
            // misunderstood is never what the person gets.
            let isPlain = StyleGuard.$isForRewrites.withValue(true) { SelfCorrection.resolve(sentence.text).slips.isEmpty }
            said += (isPlain ? parts(sentence.text) : [sentence.text]).map { ($0, index) }
        }
        guard said.count > 1, said.count <= mostSentences, wrote.count <= mostSentences else { return nil }

        let pairs = pairs(said.map(\.text), wrote.map { $0.isHeading ? nil : $0.text }, mayMove: freedom == .reshape)
        guard pairs.count > 1 else { return nil }
        var pieces = wrote.map { Optional($0) }, kept = 0, keptWords = 0
        /// What was left out, by the written sentence it follows.
        var missing: [Int: [String]] = [:], after = -1
        func isRight(_ pair: Pair) -> Bool {
            let before = pair.said.map { said[$0].text }.joined(separator: " ").replacingOccurrences(of: #",$"#, with: "", options: .regularExpression)
            let isList = pair.wrote.contains { wrote[$0].isBullet }
            let written = pair.wrote.map { (wrote[$0].isBullet ? "- " : "") + wrote[$0].text }.joined(separator: isList ? "\n" : " ")
            return StyleGuard.refusal(source: before, candidate: written, freedom: freedom, vocabulary: vocabulary, cuts: cuts) == nil
        }
        func roots(_ texts: [String]) -> Set<String> { Set(texts.flatMap(words).map(StyleGuard.root)).subtracting(StyleGuard.small) }
        var right = pairs.map { !$0.said.isEmpty && isRight($0) }
        // "I have the projector and handouts" may have lost its handouts to a sentence that is taken out. Then this one goes too.
        for _ in pairs {
            let gone = roots(pairs.indices.filter { !right[$0] }.flatMap { pairs[$0].wrote.map { wrote[$0].text } })
            let robbed = pairs.indices.filter { right[$0] && !roots(pairs[$0].said.map { said[$0].text }).subtracting(roots(pairs[$0].wrote.map { wrote[$0].text })).isDisjoint(with: gone) }
            guard !robbed.isEmpty else { break }
            robbed.forEach { right[$0] = false }
        }
        for (pair, isRight) in zip(pairs, right) {
            defer { after = pair.wrote.last ?? after }
            // Nobody said this.
            if pair.said.isEmpty { pair.wrote.forEach { pieces[$0] = nil }; continue }
            guard !isRight else { continue }
            // Parts of one sentence that follow each other are that sentence again.
            var together: [String] = []
            for (place, index) in pair.said.enumerated() {
                if place > 0, pair.said[place - 1] == index - 1, said[index].of == said[index - 1].of { together[together.count - 1] += " " + said[index].text }
                else { together.append(said[index].text) }
            }
            let own = together.map(tidied).filter { !$0.isEmpty }
            kept += own.count
            keptWords += pair.said.reduce(0) { $0 + words(said[$1].text).count }
            // Left out altogether, so it goes back in after what was said before it.
            if pair.wrote.isEmpty {
                if !own.isEmpty { missing[after, default: []] += own }
                continue
            }
            for (place, index) in pair.wrote.enumerated() {
                let lead = wrote[index].lead
                pieces[index] = place > 0 || own.isEmpty ? nil
                    : Sentence(text: wrote[index].isBullet ? own.map(withoutStop).joined(separator: "\n- ") : own.joined(separator: " "), lead: lead)
            }
        }
        guard Double(keptWords) <= Double(said.reduce(0) { $0 + words($1.text).count }) * mostKept else { return nil }
        // A heading with nothing left under it goes too.
        for index in pieces.indices where wrote[index].isHeading && !(pieces[(index + 1)...].prefix { $0?.isHeading != true }.contains { $0 != nil }) { pieces[index] = nil }
        let isList = wrote.contains(where: \.isBullet)
        for (index, lines) in missing {
            let back = isList ? lines.map { "- " + withoutStop($0) }.joined(separator: "\n") : lines.joined(separator: " ")
            if index >= 0, let piece = pieces[index] { pieces[index] = Sentence(text: piece.text + (isList ? "\n" : " ") + back, lead: piece.lead) }
            else if let first = pieces.firstIndex(where: { $0 != nil }), let piece = pieces[first] {
                pieces[first] = Sentence(text: isList ? back.dropFirst(piece.isBullet ? 2 : 0) + "\n" + (piece.isBullet ? "- " : "") + piece.text : back + " " + piece.text, lead: piece.lead)
            }
        }
        var text = ""
        for piece in pieces.compactMap({ $0 }) { text += (text.isEmpty ? String(piece.lead.drop(while: \.isWhitespace)) : piece.lead.isEmpty ? " " : piece.lead) + piece.text }
        return Result(text: text, kept: kept)
    }

    private static var corrects: some RegexComponent { /^(?:no|sorry|i mean|i meant|actually|wait|or rather|make that|scratch that|correction|hang on|hold on)\b/.ignoresCase() }

    /// Speech runs on: "my partner doesn't eat mushrooms, and we have forty minutes, oh and it's for two". Each of these is a point of
    /// its own. A sentence with an "if" is never divided, because that may hold for all of it.
    private static func parts(_ sentence: String) -> [String] {
        guard words(sentence).count >= 18, !sentence.contains(/\b(?:if|unless|until|when|whenever|once|while|whether|although|except|otherwise|either|neither)\b/.ignoresCase()) else { return [sentence] }
        let joint = /,\s+(?=(?:(?:um|uh|and|but|so|oh|then|also|please|maybe)\b,?\s+)*(?:i|i'm|i've|i'll|i'd|we|we're|we've|we'll|he|he's|she|she's|they|they're|it|it's|there|there's|that's|you|you're|my|our|don't|do not|can you|could you|would you|check|ask|tell|call|bring|send|mention|lead|keep|put|take|make|get)\s)/.ignoresCase()
        var out: [String] = [], from = sentence.startIndex
        for match in sentence.matches(of: joint) {
            let next = sentence[match.range.upperBound...].prefix { !",.!?;:".contains($0) }
            // "The left pipe, I think, is loose" is one point.
            guard words(String(sentence[from..<match.range.lowerBound])).count >= 4, words(String(next)).count >= 4 else { continue }
            out.append(sentence[from..<match.range.lowerBound] + ",")
            from = match.range.upperBound
        }
        return out + [String(sentence[from...])]
    }

    private struct Pair { var said: [Int], wrote: [Int] }

    private static func words(_ text: String) -> [String] { StyleGuard.$isForRewrites.withValue(true) { StyleGuard.Speech(text).texts } }

    /// Which written sentences came from which spoken ones. Every sentence belongs to the one on the other side that it shares
    /// most with, so none is left out of the check. Those that hang together are judged together.
    private static func pairs(_ said: [String], _ wrote: [String?], mayMove: Bool) -> [Pair] {
        let from = said.map { Set(words($0).map(StyleGuard.root)) }, to = wrote.map { $0.map { Set(words($0).map(StyleGuard.root)) } }
        func likeness(_ one: Int, _ other: Int) -> Double {
            guard let after = to[other] else { return -1 }
            let shared = from[one].intersection(after).reduce(0.0) { $0 + (StyleGuard.small.contains($1) ? 0.15 : 1) }
            // Without words in common, the one in the same place.
            return shared + 0.4 * (1 - abs(Double(one) / Double(said.count) - Double(other) / Double(wrote.count)))
        }
        var pairs: [Pair] = []
        func join(_ one: Int, _ other: Int) {
            let touched = pairs.indices.filter { pairs[$0].said.contains(one) || pairs[$0].wrote.contains(other) }
            var joined = Pair(said: [one], wrote: [other])
            for index in touched.reversed() { joined.said += pairs[index].said; joined.wrote += pairs[index].wrote; pairs.remove(at: index) }
            pairs.append(Pair(said: Set(joined.said).sorted(), wrote: Set(joined.wrote).sorted()))
        }
        let written = wrote.indices.filter { wrote[$0] != nil }
        guard !written.isEmpty else { return [] }
        /// Whether they have a word in common that says something, or several small ones.
        func isRelated(_ one: Int, _ other: Int) -> Bool { from[one].intersection(to[other]!).reduce(0.0) { $0 + (StyleGuard.small.contains($1) ? 0.15 : 1) } >= 0.4 }
        var alone: (said: [Int], wrote: [Int]) = ([], [])
        for other in written {
            let best = said.indices.max { likeness($0, other) < likeness($1, other) }!
            if isRelated(best, other) { join(best, other) } else { alone.wrote.append(other) }
        }
        for one in said.indices {
            let best = written.max { likeness(one, $0) < likeness(one, $1) }!
            if isRelated(one, best) { join(one, best) } else { alone.said.append(one) }
        }
        pairs.sort { $0.said[0] < $1.said[0] }
        func withTheRest(_ pairs: [Pair]) -> [Pair] {
            var all = pairs + alone.said.map { Pair(said: [$0], wrote: []) }
            all.sort { $0.said[0] < $1.said[0] }
            return all + alone.wrote.map { Pair(said: [], wrote: [$0]) }
        }
        guard !mayMove else { return withTheRest(pairs) }
        // Sentences that changed places are judged together.
        var index = 1
        while index < pairs.count {
            if pairs[index - 1].said.last! > pairs[index].said[0] || pairs[index - 1].wrote.last! > pairs[index].wrote[0] {
                let next = pairs.remove(at: index)
                pairs[index - 1] = Pair(said: (pairs[index - 1].said + next.said).sorted(), wrote: (pairs[index - 1].wrote + next.wrote).sorted())
                index = max(1, index - 1)
            } else { index += 1 }
        }
        return withTheRest(pairs)
    }

    private static func withoutStop(_ text: String) -> String { text.hasSuffix(".") ? String(text.dropLast()) : text }

    /// A spoken sentence without its "um" and false starts. No other word goes.
    static func tidied(_ text: String) -> String {
        var text = text
        func change(_ pattern: String, _ template: String) { text = text.replacingOccurrences(of: "(?i)" + pattern, with: template, options: .regularExpression) }
        let sound = #"\b(?:u+m+|u+h+|er+m?|h+m+)\b"#
        // "I've got this, um, spreadsheet" needs no comma, and "a week of dinners, um, my partner" does.
        change(#"(\b(?:the|a|an|this|that|these|those|my|your|our|his|her|their|its|to|of|in|on|at|by|for|from|with|is|are|was|were|be|and|but|or|so|then|because|if)),?\s+"# + sound + #",?(?=\s)"#, "$1")
        change(#",\s*"# + sound + #",?(?=\s)"#, ",")
        change(#"(?:^|(?<=\s))"# + sound + #"[,.]?(?:\s+|$)"#, "")
        change(#",\s+like,(?=\s)"#, "")
        change(#"\b(which|that|and|but|so|or|because),? (?:to be honest|you know),(?= )"#, "$1")
        change(#",\s+(?:to be honest|you know)(?=[,.!?])"#, "")
        change(#",(?:\s*,)+"#, ",")
        // "I was thinking, I was thinking we should".
        change(#"\b((?:[\p{L}\p{N}']+\s+){1,4}[\p{L}\p{N}']+),?\s+\1\b"#, "$1")
        change(#"\b(the|a|an|i|to|of|in|on|at|for|with|and|but|so|or|is|it|it's|we|he|she|they|you|my|our),?\s+\1\b"#, "$1")
        change(#"^((?:hi|hello|hey|dear)\s+\p{L}+,)\s+(?:so\s+)?the thing is,?(?=\s)"#, "$1")
        change(#"^\s*(?:(?:okay|ok|so|and|oh|well|but),?\s+)*(?:the thing is|to be honest),?\s+"#, "")
        change(#"^\s*(?:(?:(?:okay|ok|so|and|oh)\b,?|(?:well|right|alright|like|basically|anyway|yeah),)\s+)+"#, "")
        text = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: #",$"#, with: "", options: .regularExpression)
        guard text.contains(where: { $0.isLetter || $0.isNumber }), let first = text.first else { return "" }
        if let last = text.last, last.isLetter || last.isNumber {
            text += text.contains(/^(?:(?:hey|hi),?\s+)?(?:can|could|would|will|do|does|did|is|are|was|were|should|have|has)(?:n't)?\s+(?:i|you|we|he|she|they|it|there|this|that|anyone|anybody|someone|somebody)\b/.ignoresCase()) ? "?" : "."
        }
        return first.uppercased() + text.dropFirst()
    }
}
