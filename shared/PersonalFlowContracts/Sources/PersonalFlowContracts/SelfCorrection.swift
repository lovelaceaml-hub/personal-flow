import Foundation

/// What somebody finally meant when they corrected themselves: "for Ann, sorry, for Joan" is "for Joan".
/// It works on two of a kind around a correcting phrase: two names, days or numbers, or two things after the same
/// words ("the kitchen, sorry, the garage"). When it cannot tell what replaces what, the text stays as it was.
enum SelfCorrection {
    struct Slip: Hashable {
        /// What was taken back and what took its place, in small letters.
        let first: String, last: String
        let kind: Kind

        var refusal: StyleRefusal {
            switch kind {
            case .name: .name
            case .day: .date
            case .number: .number
            case .thing: .meaning
            }
        }
    }
    enum Kind { case name, day, number, thing }

    /// The text with every correction carried out, and what was corrected.
    static func resolve(_ source: String) -> (text: String, slips: [Slip]) {
        var text = source.replacingOccurrences(of: "[‘’]", with: "'", options: .regularExpression)
            // "Ask Ann, no, not Ann, ask Joan".
            .replacingOccurrences(of: #"(?i)\b(\p{L}+)(,?\s+no),?\s+not\s+\1\b"#, with: "$1$2", options: .regularExpression)
        var slips: [Slip] = [], from = 0
        // Each step makes the text shorter or moves on.
        while let cue = cue.firstMatch(in: text, range: NSRange(location: from, length: (text as NSString).length - from)) {
            if let (fixed, slip) = settle(text, cue: cue.range) {
                text = fixed
                slips.append(slip)
                from = max(0, min(cue.range.location, (text as NSString).length) - 60)
            } else {
                from = max(from + 1, NSMaxRange(cue.range))
            }
            if from >= (text as NSString).length { break }
        }
        return slips.isEmpty ? (source, []) : (text, slips)
    }

    /// One or more correcting phrases in a row, with the pauses around them.
    private static let cue: NSRegularExpression = {
        let real = #"no|wait|sorry|i\s+mean|i\s+meant|actually|or\s+rather|scratch\s+that|correction|make\s+that|hang\s+on|hold\s+on"#
        let around = #"(?:(?:um|uh|oh|well|make\s+it)\b[,\s]*)*"#
        return try! NSRegularExpression(pattern: #"(?i)[,.;\s–—-]+"# + around + #"(?:(?:"# + real + #")\b(?!')[,.;\s–—-]*"# + around + ")+")
    }()
    private static let firm = try! NSRegularExpression(pattern: #"(?i)\b(?:no,?\s+wait|wait,?\s+no|scratch\s+that|or\s+rather|correction|make\s+that|i\s+mean|i\s+meant)\b"#)

    private struct Word { let text: String, range: NSRange, isCapital: Bool, startsSentence: Bool }

    private static let word = try! NSRegularExpression(pattern: #"[$£€]?\d+(?:[.,:]\d+)*[\p{L}%]*|[\p{L}]+(?:['-][\p{L}]+)*"#)

    private static func words(_ text: String, _ range: NSRange) -> [Word] {
        let ns = text as NSString
        var end = -1
        return word.matches(in: text, range: range).map { match in
            let original = ns.substring(with: match.range)
            let gap = end < 0 ? "" : ns.substring(with: NSRange(location: end, length: match.range.location - end))
            defer { end = NSMaxRange(match.range) }
            return Word(text: original.lowercased(), range: match.range, isCapital: original.first?.isUppercase == true,
                        startsSentence: end < 0 ? range.location == 0 || "\n.!?".contains(ns.substring(with: NSRange(location: range.location - 1, length: 1))) : gap.contains { ".!?\n".contains($0) })
        }
    }

    private static let days: Set<String> = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "today", "tomorrow", "tonight", "yesterday",
        "january", "february", "march", "april", "june", "july", "august", "september", "october", "november", "december"]
    private static let numbers: Set<String> = Set("""
    one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty thirty forty
    fifty sixty seventy eighty ninety hundred thousand million first second third fourth fifth sixth seventh eighth ninth tenth half quarter
    """.split(whereSeparator: \.isWhitespace).map(String.init))
    /// What may lead up to the new value.
    private static let links: Set<String> = ["on", "at", "to", "for", "with", "by", "from", "in", "of", "until", "till", "about", "around", "the", "a", "an", "it's", "it", "is", "was", "that's", "say",
        "my", "your", "his", "her", "our", "their", "this", "that", "than", "under", "over", "into", "after", "before"]
    private static let subjects: Set<String> = ["it's", "it", "is", "was", "that's", "say"]

    private static func kind(_ word: Word) -> Kind? {
        if days.contains(word.text) { return .day }
        if word.text.contains(where: \.isNumber) || numbers.contains(word.text) || word.text.split(separator: "-").allSatisfy({ numbers.contains(String($0)) }) { return .number }
        let plain = word.text.hasSuffix("'s") ? String(word.text.dropLast(2)) : word.text
        return word.isCapital && !["i", "i'm", "i'll", "i've", "i'd", "ok", "okay"].contains(word.text) && !StyleWords.verbs.contains(StyleWords.root(plain)) && !links.contains(word.text) ? .name : nil
    }

    private static func isVerb(_ word: String) -> Bool {
        ["is", "are", "was", "were", "am", "be", "has", "have", "had", "will", "would", "can", "could", "should", "might", "must", "does", "did", "do", "thanks", "i'm", "i'll", "i've", "it's",
         "we're", "they're", "you're", "he's", "she's", "that's", "we'll", "isn't", "won't", "can't", "doesn't", "don't", "didn't"].contains(word)
            || StyleWords.past[word] != nil || StyleWords.verbs.contains(StyleWords.root(word))
    }

    /// Replaces what was taken back by what took its place, or nil when these are not two of a kind.
    private static func settle(_ text: String, cue: NSRange) -> (String, Slip)? {
        let ns = text as NSString
        // Within one line, and before the cue within one sentence.
        let line = ns.lineRange(for: NSRange(location: cue.location, length: 0))
        let before = words(text, NSRange(location: line.location, length: cue.location - line.location))
        guard let start = before.lastIndex(where: \.startsSentence) ?? (before.isEmpty ? nil : 0), NSMaxRange(cue) < NSMaxRange(line) else { return nil }
        let own = Array(before[start...])
        let after = words(text, NSRange(location: NSMaxRange(cue), length: NSMaxRange(line) - NSMaxRange(cue)))
        guard !own.isEmpty, !after.isEmpty else { return nil }
        let isFirm = firm.firstMatch(in: text, range: cue) != nil

        /// Neighbours of one kind that make one value: "twelve hundred", "Dana Reyes".
        func run(_ words: [Word], around index: Int, _ kind: Kind) -> ClosedRange<Int> {
            var low = index, high = index
            func touches(_ a: Int, _ b: Int) -> Bool { words[b].range.location - NSMaxRange(words[a].range) == 1 && Self.kind(words[a]) == kind && Self.kind(words[b]) == kind }
            guard kind == .name || kind == .number else { return low...high }
            while low > 0, touches(low - 1, low) { low -= 1 }
            while high + 1 < words.count, touches(high, high + 1) { high += 1 }
            // "Quarter past three" is one time.
            func isClock(_ place: Int) -> Bool {
                words.indices.contains(place) && words.indices.contains(place + 2) && ["past", "to"].contains(words[place + 1].text)
                    && ["quarter", "half", "five", "ten", "twenty", "twenty-five"].contains(words[place].text) && Self.kind(words[place + 2]) == .number
            }
            if kind == .number { if isClock(low - 2) { low -= 2 } else if low == high, isClock(high) { high += 2 } }
            return low...high
        }

        // "Ann brings dessert, no, Ann brings the salad": the sentence starts over, so its first try is gone.
        // "I was late, sorry, I was driving" only begins alike.
        let opening = isFirm || text[Range(cue, in: text)!].lowercased().range(of: #"\bno\b"#, options: .regularExpression) != nil
        for size in stride(from: min(6, after.count - 1), through: 2, by: -1) {
            guard let place = own.indices.last(where: { $0 + size < own.count && own[$0..<($0 + size)].map(\.text) == after[..<size].map(\.text) }),
                  own.count - place - size <= 6, opening || !["i", "we", "he", "she", "they", "you", "it", "there", "that", "this"].contains(own[place].text) else { continue }
            let old = own[(place + size)...].map(\.text), new = after[size..<min(after.count, size + old.count)].map(\.text)
            guard old != new else { return nil }
            let fixed = ns.substring(to: own[place].range.location) + ns.substring(from: after[0].range.location)
            return (fixed, Slip(first: old.joined(separator: " "), last: new.joined(separator: " "), kind: kind(after[size]) ?? .thing))
        }

        // How the new value begins: straight away, after small words, or after words said just before.
        for lead in 0..<min(4, after.count) {
            let ledBy = after[..<lead].map(\.text)
            let repeats = lead > 0 ? own.indices.last { place in
                place + lead < own.count && own.count - place - lead <= 4 && own[place..<(place + lead)].map(\.text) == ledBy
            } : nil
            guard ledBy.allSatisfy(links.contains) || repeats != nil else { continue }

            var first: ClosedRange<Int>?, last = lead...lead, found = Kind.thing, standsFor = 0
            if let kind = kind(after[lead]), let place = own.indices.last(where: { Self.kind(own[$0]) == kind && !(kind == .name && own[$0].startsSentence && lead == 0 && !after[lead].isCapital) }),
               own.count - place <= (isFirm ? 8 : 5) {
                (first, last, found) = (run(own, around: place, kind), run(after, around: lead, kind), kind)
            } else if let place = repeats, let tie = ledBy.last, links.contains(tie), !subjects.contains(tie), own.count - place - lead <= 2,
                      !own[(place + lead)...].contains(where: { isVerb($0.text) && !after[lead].text.hasSuffix("ing") }), kind(after[lead]) == nil {
                // "The kitchen, sorry, the garage", "the blue folder, no, the red folder".
                let size = own.count - place - lead
                let second = after[lead..<min(after.count, lead + size)].map(\.text), old = own[(place + lead)...].map(\.text)
                (first, last) = (place + lead...own.count - 1, lead...(size == 2 && second.last == old.last ? lead + 1 : lead))
                // "The blue curtains, I mean the green ones": the curtains stay.
                if size == 2, let one = second.last, ["one", "ones"].contains(one) { (first, last, standsFor) = (place + lead...place + lead, lead...lead, 1) }
            }
            guard var first else { continue }
            // "March 9, sorry, March 10": what differs comes after the same word.
            let more = own.count - 1 - first.upperBound
            if own[first].map(\.text) == after[last].map(\.text), found != .thing, more > 0, last.upperBound + more < after.count {
                (first, last) = (first.lowerBound...own.count - 1, last.lowerBound...last.upperBound + more)
                guard zip(own[first], after[last]).allSatisfy({ $0.text == $1.text || Self.kind($0) == Self.kind($1) && (Self.kind($0) != nil || more == 1 && !isVerb($0.text) && !isVerb($1.text)) }) else { return nil }
            }
            let old = own[first].map(\.text).joined(separator: " "), new = after[last].map(\.text).joined(separator: " ")
            guard old != new else { return nil }

            let tail = Array(own[(first.upperBound + 1)...])
            let next = last.upperBound + 1 < after.count && !ns.substring(with: NSRange(location: NSMaxRange(after[last.upperBound].range), length: after[last.upperBound + 1].range.location - NSMaxRange(after[last.upperBound].range))).contains(where: { ".!?".contains($0) })
                ? after[last.upperBound + 1] : nil
            // "Thursday at 10, no wait, Friday at 10": all of it was said again.
            let isRepeated = tail.first.map { head in next.map { $0.text == head.text || Self.kind($0) != nil && Self.kind($0) == Self.kind(head) } ?? false } ?? false
            if !isFirm, !isRepeated {
                if tail.contains(where: { isVerb($0.text) }) || tail.count > 3 { return nil }
                // "Thanks Sam, sorry, Ben is late" starts something new.
                let isJoined = next.map { $0.range.location - NSMaxRange(after[last.upperBound].range) == 1 } ?? false
                if let next, isJoined, isVerb(next.text), own[..<first.lowerBound].contains(where: { isVerb($0.text) }) { return nil }
            }

            // "On Monday, no, by Friday" changes the small word too.
            let ties = ledBy.filter { !subjects.contains($0) }
            var cut = own[first.lowerBound].range.location, link = ""
            if repeats == nil, !ties.isEmpty, first.lowerBound > 0 {
                let place = own[max(0, first.lowerBound - ties.count)..<first.lowerBound].map(\.text)
                if place != ties {
                    if links.contains(own[first.lowerBound - 1].text), !subjects.contains(own[first.lowerBound - 1].text) { cut = own[first.lowerBound - 1].range.location }
                    link = ties.joined(separator: " ") + " "
                }
            }
            let value = ns.substring(with: NSRange(location: after[last.lowerBound].range.location, length: NSMaxRange(after[last.upperBound].range) - after[last.lowerBound].range.location))
            let kept = isRepeated || tail.isEmpty ? "" : ns.substring(with: NSRange(location: NSMaxRange(own[first.upperBound].range), length: NSMaxRange(own[own.count - 1].range) - NSMaxRange(own[first.upperBound].range)))
            // "Ask Ann, I mean ask Joan, whether it came": the second comma only closed the correction.
            let rest = ns.substring(from: NSMaxRange(after[last.upperBound + standsFor].range))
                .replacingOccurrences(of: #"(?i)^,(?=\s+(?:whether|if|that|to|for|at|on|in|by|with|from|about|until|before|after)\b)"#, with: "", options: .regularExpression)
            let fixed = ns.substring(to: cut) + link + value + kept + rest
            return (fixed, Slip(first: old, last: new, kind: found))
        }
        return nil
    }
}
