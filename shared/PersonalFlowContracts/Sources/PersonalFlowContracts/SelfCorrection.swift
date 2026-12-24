import Foundation

/// What somebody finally meant when they corrected themselves: "for Ann, sorry, for Joan" is "for Joan".
/// It only settles a clear correction inside one sentence: two names, days or numbers around a correcting phrase, or
/// something said again the same way ("the kitchen, sorry, the garage", "my sister is driving, no wait, my brother is
/// driving"). Anything less clear stays as it was said and is listed in `open`, and then a rewrite must keep the phrase.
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

    /// A correcting phrase that was not carried out, and the word that must still come after it. After "sorry" that is the new
    /// value, and empty when it only apologizes.
    struct Open: Equatable { let phrase: Phrase, next: String }
    enum Phrase { case sorry, waiting, other }

    struct Reading {
        /// The text with every clear correction carried out.
        let text: String
        let slips: [Slip]
        let open: [Open]

        /// Whether a rewrite of this still corrects what this corrects, in the same direction.
        func isKept(in written: Reading) -> Bool {
            guard !open.isEmpty else { return true }
            let words = SelfCorrection.words(written.text)
            return open.allSatisfy { cue in
                words.indices.contains { place in
                    let isSaid = switch cue.phrase {
                    case .sorry: ["sorry", "apologies", "apologize", "apologise", "apology", "regret", "afraid"].contains(words[place].text)
                    case .waiting: ["wait", "hang", "hold", "moment", "minute", "second"].contains(words[place].text)
                    case .other: ["no", "wait", "scratch", "rather", "correction", "mean", "meant", "actually", "instead", "sorry"].contains(words[place].text)
                    }
                    return isSaid && (cue.next.isEmpty || words[place...].contains { StyleWords.root($0.text) == StyleWords.root(cue.next) })
                }
            }
        }
    }

    /// More corrections than this in one text are left open, so a very long text takes no longer than it should.
    private static let most = 40

    static func resolve(_ source: String) -> Reading {
        var text = source.replacingOccurrences(of: "[‘’]", with: "'", options: .regularExpression)
            // "Ask Ann, no, not Ann, ask Joan".
            .replacingOccurrences(of: #"(?i)\b((?:the\s+|a\s+|an\s+|my\s+)?\p{L}+)(,?\s+no),?\s+not\s+\1\b"#, with: "$1$2", options: .regularExpression)
        // "And then the beans, no, not the beans, the peas go in first".
        if StyleGuard.isForRewrites {
            text = text.replacingOccurrences(of: #"(?i)\b(the|a|an|my|our)\s+(\p{L}+),?\s+no,?\s+not\s+\1\s+\2,\s+(?=\1\s+\p{L})"#, with: "", options: .regularExpression)
        }
        // "Can you look at it before Thursday? Actually no, before Wednesday": the recognizer hears the pause as the end of a sentence.
        // The same small word before both, two correcting words, and nothing after the new value leave no doubt.
        if StyleGuard.isForRewrites {
            text = text.replacingOccurrences(of: #"(?i)\b(before|by|on|at|until|after)\s+(\p{L}+|\d[\d:]*)[.?]\s+(?:(?:actually|sorry|wait),?\s+no|no,?\s+(?:sorry|wait|actually)),?\s+(?=\1\s+(?:\p{L}+|\d[\d:]*)[.!?]?(?:\s*$|(?<=[.!?])\s))"#, with: "$1 $2, no wait, ", options: .regularExpression)
        }
        var slips: [Slip] = [], open: [Open] = [], from = 0
        var words = words(text)
        // An apology that opens the text may not vanish either.
        let isApology = words.first?.text == "sorry"
        while let cue = cue(in: words, from: from) {
            if slips.count < most, let (fixed, slip) = settle(text, words, cue) {
                text = fixed
                slips.append(slip)
                words = Self.words(text)
                // What was put in place may be corrected once more.
                from = 0
                open.removeAll()
            } else {
                if let phrase = cue.open { open.append(Open(phrase: phrase, next: next(words, after: cue))) }
                from = cue.words.upperBound
            }
        }
        if isApology { open.append(Open(phrase: .sorry, next: "")) }
        return Reading(text: slips.isEmpty ? source : text, slips: slips, open: open)
    }

    /// The word that tells which way an open correction goes: "coffee" in "she wants tea, sorry, coffee".
    private static func next(_ words: [Word], after cue: Cue) -> String {
        guard words.indices.contains(cue.words.upperBound) else { return "" }
        guard cue.open == .sorry else { return words[cue.words.upperBound].text }
        // "Sorry, I was driving" and "sorry about that" put nothing in place of anything.
        let value = clause(words, from: cue.words.upperBound).map { words[$0].text }.drop { links.contains($0) }
        return value.contains(where: isVerb) ? "" : value.first ?? ""
    }

    // MARK: - Words

    private enum Gap { case none, pause, stop }
    private struct Word {
        let text: String, range: NSRange, isCapital: Bool, before: Gap
        /// "In May", not "you may".
        var isMay = false
    }

    private static let word = try! NSRegularExpression(pattern: #"[$£€]?\d+(?:[.,:]\d+)*[\p{L}%]*|[\p{L}]+(?:['-][\p{L}]+)*"#)

    private static func words(_ text: String) -> [Word] {
        let ns = text as NSString
        var end = -1
        var words = word.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { match in
            let original = ns.substring(with: match.range)
            let gap = end < 0 ? "\n" : ns.substring(with: NSRange(location: end, length: match.range.location - end))
            end = NSMaxRange(match.range)
            return Word(text: original.lowercased(), range: match.range, isCapital: original.first?.isUppercase == true,
                        before: gap.contains { ".!?\n".contains($0) } ? .stop : gap.contains { ",;:–—-(".contains($0) } ? .pause : .none)
        }
        for place in words.indices where words[place].text == "may" {
            let last = place > 0 ? words[place - 1].text : "", next = place + 1 < words.count ? words[place + 1].text : ""
            words[place].isMay = ["in", "by", "until", "till", "since", "next", "last", "early", "late", "of"].contains(last)
                || words[place].isCapital && next.first?.isNumber == true
        }
        return words
    }

    // MARK: - Correcting phrases

    /// One or more correcting phrases in a row, with the fillers around them, inside one sentence.
    private struct Cue {
        let words: Range<Int>
        /// "No wait" and "I mean" only correct. "Sorry" and "wait" mean more elsewhere.
        let isFirm: Bool
        /// Says that somebody may be spoken to: "sorry Tove", "wait, Tove".
        let mayAddress: Bool
        /// "Wait 10 minutes" is something to do.
        let isOrder: Bool
        /// What a rewrite has to keep when this cannot be settled. Nil when the word may mean anything.
        let open: Phrase?
        /// "I gave it to Emil. Sorry, Tove." A new sentence never takes back what an earlier one said.
        let startsSentence: Bool
    }

    private static let phrases: [[String]] = [["scratch", "that"], ["or", "rather"], ["i", "mean"], ["i", "meant"], ["make", "that"], ["hang", "on"], ["hold", "on"],
                                              ["no"], ["wait"], ["sorry"], ["actually"], ["correction"]]
    private static let aroundCue: Set<String> = ["um", "uh", "oh", "well"]

    private static func cue(in words: [Word], from start: Int) -> Cue? {
        func phrase(_ place: Int) -> [String]? {
            phrases.first { parts in
                place + parts.count <= words.count && parts.indices.allSatisfy { words[place + $0].text == parts[$0] && ($0 == 0 || words[place + $0].before == .none) }
            }
        }
        var index = max(1, start)
        while index < words.count {
            guard let first = phrase(index) else { index += 1; continue }
            var said = [first], end = index + first.count
            while end < words.count, words[end].before != .stop {
                if let next = phrase(end) { said.append(next); end += next.count }
                else if aroundCue.contains(words[end].text) { end += 1 }
                else if words[end].text == "make", end + 1 < words.count, words[end + 1].text == "it", words[end + 1].before == .none { end += 2 }
                else { break }
            }
            // "Oh, no wait".
            while index > 1, aroundCue.contains(words[index - 1].text), words[index].before != .stop, words[index - 1].before != .stop { index -= 1 }
            let names = Set(said.map { $0.joined(separator: " ") }), last = words[index - 1].text, isLast = end == words.count || words[end].before == .stop
            let isBetweenPauses = words[index].before == .pause && (isLast || words[end].before == .pause)
            let only = names.count == 1 ? said[0].joined(separator: " ") : ""
            // "Make that shorter", "do you know what I mean", "the correction", "he said no".
            let isOther = only == "make that" && !(end < words.count && (kind(words[end]) != nil || ["a", "an", "the"].contains(words[end].text)))
                || ["i mean", "i meant"].contains(only) && ["what", "that", "how", "thing"].contains(last)
                || only == "correction" && !isBetweenPauses
                || only == "no" && isVerb(last) && words[index].before == .none
            if isOther { index = end; continue }
            let isFirm = names.count > 1 || !["no", "wait", "sorry", "actually", "hang on", "hold on"].contains(only)
            let open: Phrase? = if isFirm { .other }
                else if only == "sorry" { .sorry }
                else if only == "no", isBetweenPauses { .other }
                // Any other "no" is counted with the denials, and "wait 10 minutes" with what is to be done.
                else if ["wait", "hang on", "hold on"].contains(only), isBetweenPauses { .waiting }
                else if only == "actually", !isVerb(last), !subjects.contains(last), clause(words, from: end).count <= 3, !clause(words, from: end).contains(where: { isVerb(words[$0].text) }) { .other }
                else { nil }
            let startsSentence = words[index].before == .stop
            if startsSentence, only == "i mean" || only == "actually" { index = end; continue }
            return Cue(words: index..<end, isFirm: isFirm, mayAddress: !isFirm && ["sorry", "wait", "hang on", "hold on"].contains(only),
                       isOrder: ["wait", "hold on", "hang on"].contains(only) && !isLast && words[end].before == .none, open: open, startsSentence: startsSentence)
        }
        return nil
    }

    /// The words from here to the next pause.
    private static func clause(_ words: [Word], from start: Int) -> Range<Int> {
        guard start < words.count else { return start..<start }
        return start..<(words[(start + 1)...].firstIndex { $0.before != .none } ?? words.count)
    }

    // MARK: - Two of a kind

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
        if days.contains(word.text) || word.isMay { return .day }
        if word.text.contains(where: \.isNumber) || numbers.contains(word.text) || word.text.split(separator: "-").allSatisfy({ numbers.contains(String($0)) }) { return .number }
        let plain = word.text.hasSuffix("'s") ? String(word.text.dropLast(2)) : word.text
        return word.isCapital && !["i", "i'm", "i'll", "i've", "i'd", "ok", "okay"].contains(word.text) && !StyleWords.verbs.contains(StyleWords.root(plain)) && !links.contains(word.text) ? .name : nil
    }

    private static func isVerb(_ word: String) -> Bool {
        ["is", "are", "was", "were", "am", "be", "has", "have", "had", "will", "would", "can", "could", "should", "might", "must", "does", "did", "do", "thanks", "i'm", "i'll", "i've", "it's",
         "we're", "they're", "you're", "he's", "she's", "that's", "we'll", "isn't", "won't", "can't", "doesn't", "don't", "didn't"].contains(word)
            || StyleWords.past[word] != nil || StyleWords.verbs.contains(StyleWords.root(word))
    }

    private static let joints: Set<String> = ["and", "but", "because", "so", "if", "when", "while", "that", "which", "who", "since", "unless", "until", "whether", "then", "or"]

    /// Whether what follows the new value has a verb of its own, so it says something else: "wait, 9 kids are coming".
    private static func saysMore(_ words: [Word], after place: Int) -> Bool {
        for index in clause(words, from: place).dropFirst() {
            let word = words[index].text
            if joints.contains(word) { return false }
            guard isVerb(word) else { continue }
            if !StyleWords.verbs.contains(StyleWords.root(word)) || StyleWords.past[word] != nil || word.hasSuffix("s") || word.hasSuffix("ed") || index == place + 1 || words[index - 1].text.hasSuffix("s") { return true }
        }
        return false
    }

    /// "It was", "it is" or "it's" from here on.
    private static func isCleft(_ words: [Word], _ place: Int) -> Bool {
        words[place].text == "it's" || words[place].text == "it" && place + 1 < words.count && ["was", "is"].contains(words[place + 1].text)
    }

    /// Whether this comes on top of what was said, so it takes nothing back: "no, he can't come on Tuesday either".
    private static func addsMore(_ after: [Word]) -> Bool {
        let end = clause(after, from: 0).upperBound
        // "We like Philip, too".
        let last = end < after.count && clause(after, from: end).count == 1 ? end + 1 : end
        return after[..<last].indices.contains { place in
            ["either", "too", "also", "even"].contains(after[place].text) || after[place].text == "well" && place > 0 && after[place - 1].text == "as"
        }
    }

    /// Replaces what was taken back by what took its place, or nil when these are not clearly two of a kind.
    private static func settle(_ text: String, _ words: [Word], _ cue: Cue) -> (String, Slip)? {
        let ns = text as NSString
        guard cue.words.upperBound < words.count, words[cue.words.upperBound].before != .stop, !cue.isOrder, !cue.startsSentence else { return nil }
        let own = Array(words[(words[..<cue.words.lowerBound].lastIndex { $0.before == .stop } ?? 0)..<cue.words.lowerBound])
        let after = Array(words[cue.words.upperBound..<(words[(cue.words.upperBound + 1)...].firstIndex { $0.before == .stop } ?? words.count)])
        guard !own.isEmpty, !addsMore(after) else { return nil }
        // "Renew the passport, no wait, the passport's fine" takes back the errand and not the passport.
        // "Emil, no, Emil's sister" is somebody else.
        if let place = after.prefix(3).firstIndex(where: { word in word.text.hasSuffix("'s") && own.suffix(4).contains { $0.text + "'s" == word.text && !subjects.contains($0.text) } }),
           place + 1 == after.count || ["fine", "ok", "okay", "good", "done", "gone", "ready", "there", "here", "not", "already", "still", "sorted", "valid", "all", "in", "on"].contains(after[place + 1].text) { return nil }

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

        let opening = cue.isFirm || words[cue.words].contains { $0.text == "no" }
        // "It was Emil who painted the shed, no, it was Tove, so thank her": only the name is taken back.
        if opening, let place = own.indices.last(where: { isCleft(own, $0) }), isCleft(after, 0),
           // "I don't think it was Emil" says something else about the new name.
           own[..<place].allSatisfy({ ["um", "uh", "so", "and", "well", "oh", "okay", "ok"].contains($0.text) }) {
            func name(_ words: [Word], _ start: Int) -> ClosedRange<Int>? { start < words.count && kind(words[start]) == .name ? run(words, around: start, .name) : nil }
            let start = place + (own[place].text == "it's" ? 1 : 2), first = after[0].text == "it's" ? 1 : 2
            if let old = name(own, start), let new = name(after, first), old.upperBound + 1 < own.count, ["who", "that"].contains(own[old.upperBound + 1].text), old.lowerBound == start, new.lowerBound == first,
               new.upperBound + 1 == after.count || after[new.upperBound + 1].before != .none {
                let was = own[old].map(\.text).joined(separator: " "), now = after[new].map(\.text).joined(separator: " ")
                guard was != now else { return nil }
                func part(_ from: Int, _ to: Int) -> String { ns.substring(with: NSRange(location: from, length: to - from)) }
                let fixed = ns.substring(to: own[old.lowerBound].range.location) + part(after[new.lowerBound].range.location, NSMaxRange(after[new.upperBound].range))
                    + part(NSMaxRange(own[old.upperBound].range), NSMaxRange(own[own.count - 1].range)) + ns.substring(from: NSMaxRange(after[new.upperBound].range))
                return (fixed, Slip(first: was, last: now, kind: .name))
            }
        }

        // "Ann brings dessert, no, Ann brings the salad": the sentence starts over, so its first try is gone.
        // "I was late, sorry, I was driving" only begins alike.
        for size in stride(from: min(6, after.count - 1), through: 2, by: -1) {
            guard let place = own.indices.last(where: { $0 + size < own.count && own[$0..<($0 + size)].map(\.text) == after[..<size].map(\.text) }),
                  own.count - place - size <= 6, opening || !["i", "we", "he", "she", "they", "you", "it", "there", "that", "this"].contains(own[place].text) else { continue }
            let old = own[(place + size)...].map(\.text), new = after[size..<min(after.count, size + old.count)].map(\.text)
            guard old != new else { return nil }
            let fixed = ns.substring(to: own[place].range.location) + ns.substring(from: after[0].range.location)
            return (fixed, Slip(first: old.joined(separator: " "), last: new.joined(separator: " "), kind: kind(after[size]) ?? .thing))
        }

        // Said again the same way with something else in it: "my sister is driving, no wait, my brother is driving",
        // "before breakfast, no, after breakfast", "next Tuesday, sorry, this Tuesday", "Pia pays Sam, no, Sam pays Pia".
        let end = clause(after, from: 0).upperBound
        for size in stride(from: min(8, own.count, end), through: 2, by: -1) where size == end || links.contains(after[size].text) || joints.contains(after[size].text) {
            let old = own.suffix(size).map(\.text), new = after[..<size].map(\.text)
            let same = zip(old, new).count { $0 == $1 }, isTurned = size > 2 && old.sorted() == new.sorted()
            guard old != new, isTurned || same * 2 >= size, isTurned || old.last == new.last,
                  own[own.count - size].before != .none || !isVerb(new[0]) || own.count == size || links.contains(new[0]) else { continue }
            let differ = zip(own.suffix(size), after).filter { $0.text != $1.text }
            // "Ann said no, Joan said yes" is about two people. So is "sorry, Tove".
            if cue.mayAddress, kind(after[0]) == .name, !isTurned { continue }
            let fixed = ns.substring(to: own[own.count - size].range.location) + ns.substring(from: after[0].range.location)
            return (fixed, Slip(first: differ.map(\.0.text).joined(separator: " "), last: differ.map(\.1.text).joined(separator: " "), kind: differ.first.flatMap { kind($0.1) } ?? .thing))
        }

        // "My brother's wedding, I mean his engagement party": "his" is the brother's.
        if cue.isFirm, ["his", "her", "their"].contains(after[0].text), (2...4).contains(end), own.count > 1, own[own.count - 2].text.hasSuffix("'s"), kind(own[own.count - 1]) == nil,
           !after[..<end].contains(where: { isVerb($0.text) }) {
            let fixed = ns.substring(to: own[own.count - 1].range.location) + ns.substring(from: after[1].range.location)
            return (fixed, Slip(first: own[own.count - 1].text, last: after[1..<end].map(\.text).joined(separator: " "), kind: .thing))
        }

        // How the new value begins: straight away, after small words, or after words said just before.
        for lead in 0..<min(4, after.count) {
            let ledBy = after[..<lead].map(\.text)
            let repeats = lead > 0 ? own.indices.last { place in
                place + lead < own.count && own.count - place - lead <= 4 && own[place..<(place + lead)].map(\.text) == ledBy
            } : nil
            guard ledBy.allSatisfy(links.contains) || repeats != nil else { continue }

            var first: ClosedRange<Int>?, last = lead...lead, found = Kind.thing, standsFor = 0
            if let kind = kind(after[lead]), let place = own.indices.last(where: { Self.kind(own[$0]) == kind && !(kind == .name && $0 == 0 && lead == 0 && !after[lead].isCapital) }),
               own.count - place <= (cue.isFirm ? 8 : 5) {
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
            // "The job went to Emil, sorry Tove" may speak to Tove. "To Emil, sorry, to Tove" does not.
            if cue.mayAddress, found == .name, lead == 0 { return nil }
            // "March 9, sorry, March 10": what differs comes after the same word.
            let more = own.count - 1 - first.upperBound
            if own[first].map(\.text) == after[last].map(\.text), found != .thing, more > 0, last.upperBound + more < after.count {
                (first, last) = (first.lowerBound...own.count - 1, last.lowerBound...last.upperBound + more)
                guard zip(own[first], after[last]).allSatisfy({ $0.text == $1.text || Self.kind($0) == Self.kind($1) && (Self.kind($0) != nil || more == 1 && !isVerb($0.text) && !isVerb($1.text)) }) else { return nil }
            }
            let old = own[first].map(\.text).joined(separator: " "), new = after[last].map(\.text).joined(separator: " ")
            guard old != new else { return nil }

            let tail = Array(own[(first.upperBound + 1)...])
            let next = last.upperBound + 1 < after.count ? after[last.upperBound + 1] : nil
            // "Thursday at 10, no wait, Friday at 10": all of it was said again.
            let isRepeated = tail.first.map { head in next.map { $0.text == head.text || Self.kind($0) != nil && Self.kind($0) == Self.kind(head) } ?? false } ?? false
            // What was taken back comes right before the phrase, and what follows says nothing of its own.
            if tail.contains(where: { isVerb($0.text) }) && !(cue.isFirm && !isRepeated) || !cue.isFirm && !isRepeated && tail.count > 3 { return nil }
            // Unless it began with the same verb: "tell Ruben, sorry, tell Ines the boxes are here".
            let isLed = repeats.map { $0 + lead == first.lowerBound } ?? false && ledBy.contains { StyleWords.verbs.contains(StyleWords.root($0)) && !links.contains($0) }
            if saysMore(after, after: last.upperBound), !isLed, !(cue.isFirm && found == .day) { return nil }
            // "At 5, wait, 2 more things": a time is no amount. "At 5, no, 6 tomorrow" and "8 o'clock" are times.
            if found == .number, tail.isEmpty, first.lowerBound > 0, ["at", "by", "until", "till", "before", "after"].contains(own[first.lowerBound - 1].text), !ledBy.contains(own[first.lowerBound - 1].text), let other = next, other.before == .none,
               !links.contains(other.text), !joints.contains(other.text), Self.kind(other) == nil, !["am", "pm", "a", "p", "o'clock", "sharp"].contains(other.text) { return nil }
            // "I need 2 minutes, hang on, 1 thing": minutes are not things.
            if found == .number, let unit = tail.first, let other = next, other.before == .none, !isRepeated, !links.contains(unit.text), !links.contains(other.text), !joints.contains(other.text) { return nil }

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
